import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_controller.dart';
import '../main.dart';
import '../services/permission_service.dart';
import '../theme.dart';
import '../widgets/rabta_logo.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  final PermissionService _permissions = PermissionService();
  late final TextEditingController _name = TextEditingController(
    text: widget.controller.callsign,
  );
  bool _loading = true;
  bool _requesting = false;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    await _permissions.load();
    if (!mounted) return;
    setState(() => _loading = false);
    // Returning user with everything in place goes straight in.
    if (widget.controller.callsign.isNotEmpty && _permissions.ready) _enter();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Re-check after the user returns from system settings.
    if (state == AppLifecycleState.resumed && !_loading && !_requesting) {
      _permissions.refresh().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _grant() async {
    setState(() => _requesting = true);
    await _permissions.requestAll(() {
      if (mounted) setState(() {});
    });
    if (mounted) setState(() => _requesting = false);
  }

  Future<void> _enter() async {
    if (_left) return;
    final name = _name.text.replaceAll('|', ' ').trim();
    if (name.isEmpty) return;
    _left = true;
    await widget.controller.setCallsign(name);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => HomeShell(controller: widget.controller),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _name.dispose();
    super.dispose();
  }

  Widget _row(IconData icon, Color color, String title, String subtitle) =>
      ListTile(
        dense: true,
        leading: Icon(icon, color: color),
        title: Text(title),
        subtitle: Text(subtitle),
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final canEnter = _name.text.trim().isNotEmpty && _permissions.ready;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Center(child: RabtaLogo(size: 96)),
            const SizedBox(height: 8),
            const Text(
              'RabtaOffline',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.bold,
                color: kEmerald,
              ),
            ),
            const Text(
              'Mesh radio for places with no signal',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _name,
              maxLength: 24,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Callsign',
                hintText: 'Furqan - COMSATS',
              ),
            ),
            for (final item in _permissions.items)
              _row(
                item.granted ? Icons.check_circle : Icons.radio_button_off,
                item.granted ? kEmerald : kAmber,
                item.title,
                item.status.isPermanentlyDenied
                    ? 'Blocked. Enable it in app settings.'
                    : item.reason,
              ),
            _row(
              _permissions.locationOn ? Icons.check_circle : Icons.location_off,
              _permissions.locationOn ? kEmerald : kAmber,
              'Location switched on',
              'Also keep Bluetooth and Wi-Fi switched on',
            ),
            const SizedBox(height: 12),
            if (!_permissions.allGranted)
              FilledButton(
                onPressed: _requesting ? null : _grant,
                child: const Text('Grant permissions'),
              ),
            if (_permissions.blocked)
              TextButton(
                onPressed: openAppSettings,
                child: const Text('Open app settings'),
              ),
            if (!_permissions.locationOn)
              TextButton(
                onPressed: _permissions.openLocationSettings,
                child: const Text('Turn on location'),
              ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: canEnter ? _enter : null,
              child: const Text('Join the mesh'),
            ),
            const SizedBox(height: 16),
            Text(
              'Not a replacement for emergency services or a satellite '
              'beacon. Messages travel through nearby phones running this '
              'app. Direct text is end-to-end encrypted after both people '
              'verify identities. Voice, open-frequency messages and SOS '
              'are not end-to-end encrypted.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
