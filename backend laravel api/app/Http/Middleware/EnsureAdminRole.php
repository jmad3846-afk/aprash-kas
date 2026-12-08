<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class EnsureAdminRole
{
    /**
     * Allow only admin accounts to access desktop/admin endpoints.
     */
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();

        if (! $user || ! $user->isAdmin()) {
            return response()->json([
                'message' => 'هذا الإجراء متاح للمدير فقط.',
                'error' => 'forbidden',
            ], 403);
        }

        return $next($request);
    }
}
