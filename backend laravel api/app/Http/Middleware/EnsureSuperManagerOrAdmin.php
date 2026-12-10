<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class EnsureSuperManagerOrAdmin
{
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();
        if (! $user || (! $user->isSuperManager() && ! $user->isAdmin())) {
            return response()->json(['message' => 'هذه الشاشة متاحة للمدير الأعلى فقط.', 'error' => 'forbidden'], 403);
        }
        return $next($request);
    }
}
