import 'dart:async';

import 'package:flutter/material.dart';

import 'app_controller.dart';
import 'models/mesh_models.dart';
import 'screens/onboarding_screen.dart';
import 'screens/radar_screen.dart';
import 'screens/walkie_screen.dart';
import 'theme.dart';
import 'widgets/rabta_logo.dart';
import 'widgets/sos_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  await controller.init();
  runApp(RabtaApp(controller: controller));
}

class RabtaApp extends StatelessWidget {
  const RabtaApp({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'RabtaOffline',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    // Permissions can be revoked at any time, so each launch checks them.
    home: OnboardingScreen(controller: controller),
  );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});
  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  StreamSubscription<ChatMessage>? _sosSub;
  final List<ChatMessage> _pendingAlerts = [];
  bool _showingAlert = false;

  AppController get c => widget.controller;

  void _setTab(int i) {
    FocusScope.of(context).unfocus();
    c.walkieVisible = i == 1;
    if (i == 1) c.selectChat(c.activeChat); // Clears its unread count.
    setState(() => _tab = i);
  }

  void _openChat(String nodeId) {
    c.selectChat(nodeId);
    _setTab(1);
  }

  @override
  void initState() {
    super.initState();
    _sosSub = c.sosAlerts.listen((message) {
      _pendingAlerts.add(message);
      _showAlerts();
    });
    c.startMesh();
  }

  Future<void> _showAlerts() async {
    if (_showingAlert) return;
    _showingAlert = true;
    while (_pendingAlerts.isNotEmpty && mounted) {
      await showIncomingSos(context, _pendingAlerts.removeAt(0));
    }
    await c.audio.stopAlarm();
    _showingAlert = false;
  }

  @override
  void dispose() {
    _sosSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: ListenableBuilder(
        listenable: Listenable.merge([c.mesh, c]),
        builder: (_, _) => Row(
          children: [
            const RabtaLogo(size: 34, decorative: true),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'RABTA OFFLINE',
                      style: TextStyle(
                        fontSize: 16,
                        color: kEmerald,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  Text(
                    '${c.callsign} · ${c.mesh.connectedPeers.length} direct '
                    '· ${c.mesh.nodes.length} heard'
                    '${c.pendingCount > 0 ? ' · ${c.pendingCount} waiting' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: kDanger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => showSosDialog(context, c),
            icon: const Icon(Icons.warning_amber_rounded),
            label: const Text('SOS'),
          ),
        ),
      ],
    ),
    body: IndexedStack(
      index: _tab,
      children: [
        RadarScreen(controller: c, active: _tab == 0, onMessage: _openChat),
        WalkieScreen(controller: c),
      ],
    ),
    bottomNavigationBar: ListenableBuilder(
      listenable: c,
      builder: (_, _) => NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _setTab,
        destinations: [
          const NavigationDestination(icon: Icon(Icons.radar), label: 'Radar'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: c.totalUnread > 0,
              label: Text('${c.totalUnread}'),
              child: const Icon(Icons.mic),
            ),
            label: 'Walkie',
          ),
        ],
      ),
    ),
  );
}
