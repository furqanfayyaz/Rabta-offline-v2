import 'dart:math';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models/mesh_models.dart';
import '../theme.dart';

class RadarScreen extends StatefulWidget {
  const RadarScreen({
    super.key,
    required this.controller,
    required this.active,
    required this.onMessage,
  });
  final AppController controller;
  final bool active;

  /// Open the chat with this phone.
  final void Function(String nodeId) onMessage;

  @override
  State<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends State<RadarScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep =
      AnimationController(vsync: this, duration: const Duration(seconds: 3));

  @override
  void initState() {
    super.initState();
    if (widget.active) _sweep.repeat();
  }

  @override
  void didUpdateWidget(RadarScreen old) {
    super.didUpdateWidget(old);
    // Stop animating while hidden to save battery.
    if (widget.active && !_sweep.isAnimating) _sweep.repeat();
    if (!widget.active) _sweep.stop();
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(text.toUpperCase(),
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: kEmerald, letterSpacing: 1.5)),
      );

  Widget _wifiNote(AppController c) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(c.onWifi ? Icons.wifi : Icons.wifi_off,
                size: 16, color: c.onWifi ? kEmerald : Colors.grey),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                c.onWifi
                    ? (c.wifiHasInternet
                        ? 'On Wi-Fi. Phones on this network can link over it.'
                        : 'On Wi-Fi without internet. Phones on this network '
                            'can still link over it.')
                    : 'Not on Wi-Fi. Join the same Wi-Fi on both phones to '
                        'use it; Bluetooth works without.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      );

  List<Widget> _contactTiles(AppController c) {
    final direct = c.mesh.peers.values.map((p) => p.nodeId).toSet();
    final others =
        c.sortedContacts.where((x) => !direct.contains(x.nodeId)).toList();
    if (others.isEmpty) return const [];
    return [
      _header('Saved contacts'),
      for (final contact in others)
        ListTile(
          leading: Icon(Icons.person,
              color: c.isOnline(contact.nodeId) ? Colors.cyanAccent : Colors.grey),
          title: Text(contact.name),
          subtitle: Text(c.isOnline(contact.nodeId)
              ? 'via relay, ${c.mesh.nodes[contact.nodeId]?.hops ?? '?'} hops'
              : 'out of range, messages will wait'),
          trailing: IconButton(
            tooltip: 'Message',
            icon: const Icon(Icons.chat, color: kEmerald),
            onPressed: () => widget.onMessage(contact.nodeId),
          ),
        ),
    ];
  }

  List<_Blip> _blips() {
    final mesh = widget.controller.mesh;
    final direct = <String>{};
    final blips = <_Blip>[];
    for (final p in mesh.peers.values) {
      direct.add(p.nodeId);
      blips.add(_Blip(p.nodeId, p.deviceName, 1,
          p.status == PeerStatus.connected ? kEmerald : kAmber));
    }
    for (final n in mesh.nodes.values) {
      if (!direct.contains(n.nodeId)) {
        blips.add(_Blip(n.nodeId, n.name, n.hops, Colors.cyanAccent));
      }
    }
    return blips;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final mesh = c.mesh;
    return ListenableBuilder(
      listenable: Listenable.merge([mesh, c]),
      builder: (context, _) => Column(
        children: [
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: CustomPaint(
                size: Size.infinite,
                painter: _RadarPainter(_sweep, _blips()),
              ),
            ),
          ),
          Text(
            'Mesh depth: ${mesh.maxHops} hop(s). Rings show hops, '
            'not distance or direction.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (mesh.error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(mesh.error!,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: kDanger)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Icon(mesh.running ? Icons.sensors : Icons.sensors_off,
                    color: mesh.running ? kEmerald : kDanger),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(mesh.running ? 'Scanning' : 'Radio stopped')),
                OutlinedButton(
                  onPressed: () async {
                    await mesh.stop();
                    await widget.controller.startMesh();
                  },
                  child: const Text('Restart radio'),
                ),
              ],
            ),
          ),
          _wifiNote(c),
          Expanded(
            flex: 2,
            child: ListView(
              children: [
                _header('Nearby now'),
                if (mesh.peers.isEmpty)
                  const ListTile(
                      dense: true, title: Text('No phones in range yet')),
                for (final p in mesh.peers.values)
                  ListTile(
                    leading: Icon(Icons.smartphone,
                        color: p.status == PeerStatus.connected
                            ? kEmerald
                            : kAmber),
                    title: Text(p.deviceName),
                    subtitle: Text(p.status.name),
                    trailing: p.status == PeerStatus.discovered
                        ? FilledButton(
                            onPressed: () => mesh.connect(p.endpointId),
                            child: const Text('Connect'),
                          )
                        : (p.nodeId.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Message',
                                icon: const Icon(Icons.chat, color: kEmerald),
                                onPressed: () => widget.onMessage(p.nodeId),
                              )),
                  ),
                ..._contactTiles(c),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Blip {
  _Blip(this.id, this.name, this.hops, this.color);
  final String id;
  final String name;
  final int hops;
  final Color color;
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.sweep, this.blips) : super(repaint: sweep);
  final Animation<double> sweep;
  final List<_Blip> blips;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 4;
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..color = kEmeraldDim;
    for (var ring = 1; ring <= 3; ring++) {
      canvas.drawCircle(center, radius * ring / 3, grid);
    }
    canvas.drawLine(center - Offset(radius, 0), center + Offset(radius, 0), grid);
    canvas.drawLine(center - Offset(0, radius), center + Offset(0, radius), grid);

    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(sweep.value * 2 * pi);
    canvas.translate(-center.dx, -center.dy);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = SweepGradient(
          colors: [
            kEmerald.withValues(alpha: 0),
            kEmerald.withValues(alpha: 0.4),
            kEmerald.withValues(alpha: 0),
          ],
          stops: const [0.75, 0.999, 1],
        ).createShader(rect),
    );
    canvas.restore();

    canvas.drawCircle(center, 7, Paint()..color = Colors.white);
    for (final blip in blips) {
      // A stable angle per phone; the radius reflects hop count.
      final angle = (blip.id.hashCode % 360) * pi / 180;
      final r = radius * (blip.hops.clamp(1, 3) - 0.4) / 3;
      final pos = center + Offset(cos(angle), sin(angle)) * r;
      canvas.drawCircle(
        pos,
        12,
        Paint()
          ..color = blip.color.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      canvas.drawCircle(pos, 6, Paint()..color = blip.color);
      final label = TextPainter(
        text: TextSpan(
            text: blip.name,
            style: const TextStyle(color: Colors.white, fontSize: 11)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 90);
      label.paint(canvas, pos + Offset(-label.width / 2, 10));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => true;
}
