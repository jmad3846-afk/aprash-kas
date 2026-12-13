import 'package:flutter_riverpod/flutter_riverpod.dart';

class WarehouseLiveStock {
  final Map<int, double> desktopSnapshot;
  final Map<int, double> remoteAdjustments;

  const WarehouseLiveStock({
    this.desktopSnapshot = const {},
    this.remoteAdjustments = const {},
  });
}

final warehouseLiveStockProvider = StateProvider<WarehouseLiveStock>(
  (ref) => const WarehouseLiveStock(),
);
