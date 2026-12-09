<?php

namespace App\Providers;

use App\Support\Utf8ResponseFactory;
use Illuminate\Contracts\Routing\ResponseFactory as ResponseFactoryContract;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    /**
     * Register any application services.
     */
    public function register(): void
    {
        $this->app->bind(ResponseFactoryContract::class, function ($app) {
            return new Utf8ResponseFactory(
                $app->make(\Illuminate\Contracts\View\Factory::class),
                $app->make(\Illuminate\Routing\Redirector::class)
            );
        });
    }

    /**
     * Bootstrap any application services.
     */
    public function boot(): void
    {
        //
    }
}
