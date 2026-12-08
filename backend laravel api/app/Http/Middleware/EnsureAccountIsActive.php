<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class EnsureAccountIsActive
{
    /**
     * Reject any authenticated request if the account has been deactivated.
     */
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();

        if ($user && ! $user->is_active) {
            return response()->json([
                'message' => 'هذا الحساب معطّل. تواصل مع المدير لإعادة تفعيله.',
                'error' => 'account_inactive',
            ], 403);
        }

        return $next($request);
    }
}
