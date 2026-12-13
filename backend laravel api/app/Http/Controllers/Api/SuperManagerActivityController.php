<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\SuperManagerActivity;
use App\Services\SuperManagerActivityService;
use App\Services\UnifiedBalanceService;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;

class SuperManagerActivityController extends Controller
{
    private const CASHBOXES = [
        'GENERAL_SYP' => 'عام سوري',
        'GENERAL_USD' => 'عام دولار',
        'SHAM_SYP' => 'شام كاش سوري',
        'SHAM_USD' => 'شام كاش دولار',
    ];

    public function index(Request $request, UnifiedBalanceService $balances)
    {
        if ($request->user()?->isSuperManager()) {
            $live = $balances->calculate(includeUnapproved: true);
            $people = $this->peopleBalances();
            return response()->json([
                'updated_at' => $live['generated_at'],
                'live_totals' => [
                    'fuel_totals' => $live['fuel_totals'],
                    'cashbox_totals' => $live['cashbox_totals'],
                ],
                'people_balances' => $people,
            ]);
        }

        $query = SuperManagerActivity::query();
        if ($request->filled('source_account')) {
            $query->where('source_account_name', $request->string('source_account')->toString());
        }
        $cashboxRows = (clone $query)->select('cashbox_code', 'currency', DB::raw('SUM(amount) as balance'),
            DB::raw('SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END) as inflows'),
            DB::raw('SUM(CASE WHEN amount < 0 THEN -amount ELSE 0 END) as outflows'), DB::raw('COUNT(*) as count'))
            ->groupBy('cashbox_code', 'currency')->get()->keyBy('cashbox_code');

        $totals = [];
        foreach (['SYP', 'USD'] as $currency) {
            $totals[$currency] = [
                'inflows' => (float) (clone $query)->where('currency', $currency)->where('amount', '>', 0)->sum('amount'),
                'outflows' => abs((float) (clone $query)->where('currency', $currency)->where('amount', '<', 0)->sum('amount')),
                'net' => (float) (clone $query)->where('currency', $currency)->sum('amount'),
                'count' => (int) (clone $query)->where('currency', $currency)->count(),
            ];
        }

        $cashboxes = collect(self::CASHBOXES)->map(function ($name, $code) use ($cashboxRows) {
            $row = $cashboxRows->get($code);
            return [
                'code' => $code, 'name' => $name, 'currency' => str_ends_with($code, '_USD') ? 'USD' : 'SYP',
                'balance' => (float) ($row->balance ?? 0), 'inflows' => (float) ($row->inflows ?? 0),
                'outflows' => (float) ($row->outflows ?? 0), 'count' => (int) ($row->count ?? 0),
            ];
        })->values();

        $groups = (clone $query)->select('source_account_name', DB::raw('SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END) as inflows'),
            DB::raw('SUM(CASE WHEN amount < 0 THEN -amount ELSE 0 END) as outflows'), DB::raw('SUM(amount) as net'), DB::raw('COUNT(*) as count'),
            DB::raw("SUM(CASE WHEN currency = 'SYP' AND amount > 0 THEN amount ELSE 0 END) as inflows_syp"),
            DB::raw("SUM(CASE WHEN currency = 'SYP' AND amount < 0 THEN -amount ELSE 0 END) as outflows_syp"),
            DB::raw("SUM(CASE WHEN currency = 'SYP' THEN amount ELSE 0 END) as net_syp"),
            DB::raw("SUM(CASE WHEN currency = 'USD' AND amount > 0 THEN amount ELSE 0 END) as inflows_usd"),
            DB::raw("SUM(CASE WHEN currency = 'USD' AND amount < 0 THEN -amount ELSE 0 END) as outflows_usd"),
            DB::raw("SUM(CASE WHEN currency = 'USD' THEN amount ELSE 0 END) as net_usd"))
            ->groupBy('source_account_name')->orderBy('source_account_name')->get();
        $activities = (clone $query)->orderByDesc('occurred_at')->orderByDesc('id')->limit(1000)->get();

        return response()->json([
            'cashboxes' => $cashboxes,
            'totals' => $totals,
            'unified_balances' => $balances->calculate(),
            'groups' => $groups,
            'activities' => $activities,
            'cleared_at' => DB::table('super_manager_state')->where('id', 1)->value('cleared_at'),
        ]);
    }

    /** Build the same signed remaining balance used by account statements:
     * positive means receivable, negative means payable. The UUID upserted
     * invoice/voucher rows are aggregated once, regardless of approval state.
     */
    private function peopleBalances(): array
    {
        $rows = [];
        // Desktop Home and its statements use each person's current signed
        // balance columns as the authority. Rebuild the summary from the same
        // snapshots; do not overlay backend pending rows, which are not yet in
        // Desktop statements (that overlay caused pending SYP balances to show
        // up only in Super Manager and made the two screens disagree).
        $parties = DB::table('parties')->select('id', 'name', 'balance', 'balance_usd', 'updated_at')->get();
        foreach ($parties as $party) {
            foreach ([
                'SYP' => (float) $party->balance,
                'USD' => (float) $party->balance_usd,
            ] as $currency => $remaining) {
                if (abs($remaining) < 0.005) continue;
                $rows[] = [
                    'party_id' => (int) $party->id,
                    'name' => (string) $party->name,
                    'currency' => $currency,
                    'remaining' => $remaining,
                ];
            }
        }
        usort($rows, static fn ($a, $b) => strcmp($a['name'], $b['name']) ?: strcmp($a['currency'], $b['currency']));
        $totals = ['receivable' => ['SYP' => 0.0, 'USD' => 0.0], 'payable' => ['SYP' => 0.0, 'USD' => 0.0]];
        foreach ($rows as $row) {
            $currency = $row['currency'] === 'USD' ? 'USD' : 'SYP';
            $side = $row['remaining'] > 0 ? 'receivable' : 'payable';
            $totals[$side][$currency] += abs($row['remaining']);
        }
        return [
            'people' => $rows,
            'totals' => $totals,
            'diagnostics' => [
                'source' => 'desktop_party_balances',
                'people_with_balances' => count(array_unique(array_column($rows, 'party_id'))),
                'latest_party_sync_at' => $parties->max('updated_at'),
                'unapproved_backend_movements_included' => false,
            ],
        ];
    }

    public function ingestDesktop(Request $request, SuperManagerActivityService $service)
    {
        $data = $request->validate([
            'entries' => ['required', 'array', 'max:500'],
            'entries.*.uuid' => ['required', 'string', 'max:128'],
            'entries.*.source_account_name' => ['required', 'string', 'max:255'],
            'entries.*.movement_type' => ['required', 'string', 'max:80'],
            'entries.*.cashbox_code' => ['required', Rule::in(array_keys(self::CASHBOXES))],
            'entries.*.currency' => ['required', Rule::in(['SYP', 'USD'])],
            'entries.*.amount' => ['required', 'numeric'],
            'entries.*.occurred_at' => ['nullable', 'date'],
            'entries.*.source_created_at' => ['nullable', 'date'],
        ]);

        $processed = [];
        DB::transaction(function () use ($data, $service, &$processed) {
            foreach ($data['entries'] as $entry) {
                $service->record($entry['uuid'], $entry['source_account_name'], null, 'desktop',
                    $entry['movement_type'], $entry['cashbox_code'], $entry['currency'], (float) $entry['amount'],
                    $entry['occurred_at'] ?? null, $entry['source_created_at'] ?? null);
                $processed[] = $entry['uuid'];
            }
        });
        return response()->json(['message' => 'تمت مزامنة سجل المدير الأعلى.', 'processed_uuids' => $processed]);
    }

    public function clear(Request $request)
    {
        $request->validate(['confirmation' => ['required', Rule::in(['تفريغ'])]]);
        DB::transaction(function () {
            $now = now();
            SuperManagerActivity::query()->delete();
            DB::table('super_manager_state')->where('id', 1)->update(['cleared_at' => $now]);
        });
        return response()->json(['message' => 'تم تفريغ سجل المدير الأعلى فقط.']);
    }
}
