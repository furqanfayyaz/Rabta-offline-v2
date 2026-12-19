import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class PermissionItem {
  PermissionItem(this.permission, this.title, this.reason);
  final Permission permission;
  final String title;
  final String reason;
  PermissionStatus status = PermissionStatus.denied;
  bool get granted => status.isGranted;
}

class PermissionService {
  static const MethodChannel _device = MethodChannel('rabta/device');

  final List<PermissionItem> items = [];
  bool locationOn = false;

  Future<void> load() async {
    final sdk = await _device.invokeMethod<int>('sdkInt') ?? 34;
    items
      ..clear()
      ..addAll([
        PermissionItem(Permission.location, 'Precise location',
            'Android requires it to discover nearby phones'),
        if (sdk >= 31) ...[
          PermissionItem(
              Permission.bluetoothScan, 'Bluetooth scan', 'Find peers'),
          PermissionItem(Permission.bluetoothAdvertise,
              'Bluetooth advertise', 'Let peers find you'),
          PermissionItem(Permission.bluetoothConnect, 'Bluetooth connect',
              'Exchange messages'),
        ],
        if (sdk >= 33)
          PermissionItem(Permission.nearbyWifiDevices, 'Nearby Wi-Fi devices',
              'Faster voice transfer'),
        if (sdk <= 29)
          PermissionItem(Permission.storage, 'File access',
              'Open received voice notes'),
        PermissionItem(
            Permission.microphone, 'Microphone', 'Push-to-talk voice'),
      ]);
    await refresh();
  }

  Future<void> refresh() async {
    for (final item in items) {
      item.status = await item.permission.status;
    }
    locationOn = await Permission.location.serviceStatus.isEnabled;
  }

  /// Asks one permission at a time so each system dialog has clear context.
  Future<void> requestAll(void Function() onProgress) async {
    for (final item in items) {
      if (item.granted) continue;
      item.status = await item.permission.request();
      onProgress();
    }
    await refresh();
  }

  bool get allGranted => items.isNotEmpty && items.every((i) => i.granted);
  bool get blocked => items.any((i) => i.status.isPermanentlyDenied);
  bool get ready => allGranted && locationOn;

  Future<void> openLocationSettings() =>
      _device.invokeMethod<void>('openLocationSettings');
}
