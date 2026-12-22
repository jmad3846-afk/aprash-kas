<?php

use App\Http\Controllers\Api\AccountManagementController;
use App\Http\Controllers\Api\AdminController;
use App\Http\Controllers\Api\AdminBalanceController;
use App\Http\Controllers\Api\AuthController;
use App\Http\Controllers\Api\DesktopController;
use App\Http\Controllers\Api\SyncController;
use Illuminate\Support\Facades\Route;

/*
|--------------------------------------------------------------------------
| Public routes
|--------------------------------------------------------------------------
*/
Route::post('/auth/login', [AuthController::class, 'login']);

/*
|--------------------------------------------------------------------------
| Authenticated routes (Sanctum) — any active account
|--------------------------------------------------------------------------
*/
Route::middleware(['auth:sanctum', 'account.active'])->group(function () {
    Route::post('/auth/logout', [AuthController::class, 'logout']);
    Route::get('/auth/me', [AuthController::class, 'me']);

    // مزامنة الموبايل: سحب البيانات المرجعية + دفع الحركات
    Route::get('/sync/reference', [SyncController::class, 'pullReference']);
    Route::get('/sync/warehouses', [SyncController::class, 'pullWarehouses']);
    Route::post('/sync/push', [SyncController::class, 'push']);

    // استقبال تحديثات البيانات المرجعية من الديسكتوب
    Route::post('/sync/reference', [SyncController::class, 'pushReference']);

    // جلب حالات اعتماد الحركات (uuid + approval_status) للموبايل
    Route::get('/sync/status', [SyncController::class, 'status']);
    Route::post('/sync/cashbox-transfers/{uuid}/decision', [SyncController::class, 'decideCashboxTransfer']);

    // أرصدة محافظ العامل (للموبايل)
    Route::get('/sync/wallet', [SyncController::class, 'walletSummary']);
});

/*
|--------------------------------------------------------------------------
| Desktop routes — admin only (برنامج الديسكتوب)
|--------------------------------------------------------------------------
*/
Route::middleware(['auth:sanctum', 'account.active', 'admin'])->prefix('desktop')->group(function () {
    Route::get('/pending', [DesktopController::class, 'pending']);
    Route::patch('/invoices/{invoice}', [DesktopController::class, 'updatePendingInvoice']);
    Route::patch('/vouchers/{voucher}', [DesktopController::class, 'updatePendingVoucher']);
    Route::get('/warehouses', [DesktopController::class, 'warehouses']);
    Route::patch('/warehouse-transfers/{transfer}', [DesktopController::class, 'updateWarehouseTransfer']);
    Route::patch('/cashbox-transfers/{transfer}', [DesktopController::class, 'updateCashboxTransfer']);
    Route::post('/cashbox-transfers', [DesktopController::class, 'createAccountCashboxTransfer']);
    Route::post('/warehouse-transfers/{transfer}/reject', [DesktopController::class, 'rejectWarehouseTransfer']);
    Route::post('/approve', [DesktopController::class, 'approve']);
    Route::post('/approve-batch', [DesktopController::class, 'approveBatch']);

    Route::get('/daily-report/{date}', [DesktopController::class, 'dailyReport']);
    Route::put('/daily-report/{date}', [DesktopController::class, 'saveDailyReport']);

    Route::get('/shifts', [DesktopController::class, 'shifts']);
    Route::get('/wallet', [DesktopController::class, 'wallet']);
    Route::get('/mtn/balance', [DesktopController::class, 'mtnBalance']);
    Route::post('/mtn/topups', [DesktopController::class, 'storeMtnTopup']);
    Route::post('/mtn/movements', [DesktopController::class, 'storeMtnMovement']);
    Route::post('/mtn/invoice-expenses', [DesktopController::class, 'storeMtnInvoiceExpense']);

    Route::get('/accounts', [DesktopController::class, 'accounts']);
    Route::patch('/accounts/{account}/toggle-active', [DesktopController::class, 'toggleActive']);
});

/*
|--------------------------------------------------------------------------
| Admin routes — لوحة المتابعة الشاملة + إدارة الحسابات (admin فقط)
|--------------------------------------------------------------------------
*/
Route::middleware(['auth:sanctum', 'account.active', 'admin'])->prefix('admin')->group(function () {
    Route::get('/overview', [AdminController::class, 'overview']);
    Route::get('/balances', [AdminBalanceController::class, 'show']);
    Route::post('/balances/desktop-snapshot', [AdminBalanceController::class, 'publishDesktop']);

    // إدارة الحسابات: إنشاء / تعديل / تعطيل / حذف
    Route::get('/accounts', [AccountManagementController::class, 'index']);
    Route::post('/accounts', [AccountManagementController::class, 'store']);
    Route::patch('/accounts/{account}', [AccountManagementController::class, 'update']);
    Route::delete('/accounts/{account}', [AccountManagementController::class, 'destroy']);
    Route::post('/super-manager/desktop-activities', [\App\Http\Controllers\Api\SuperManagerActivityController::class, 'ingestDesktop']);
});

Route::middleware(['auth:sanctum', 'account.active', 'super-manager'])->prefix('super-manager')->group(function () {
    Route::get('/activity', [\App\Http\Controllers\Api\SuperManagerActivityController::class, 'index']);
    Route::post('/clear', [\App\Http\Controllers\Api\SuperManagerActivityController::class, 'clear']);
});

Route::middleware(['auth:sanctum', 'account.active', 'admin'])->prefix('admin/super-manager')->group(function () {
    Route::get('/activity', [\App\Http\Controllers\Api\SuperManagerActivityController::class, 'index']);
    Route::post('/clear', [\App\Http\Controllers\Api\SuperManagerActivityController::class, 'clear']);
});
