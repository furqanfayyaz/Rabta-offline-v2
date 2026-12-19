import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../models/mesh_models.dart';
import '../theme.dart';

Future<void> showSosDialog(BuildContext context, AppController controller) async {
  final messenger = ScaffoldMessenger.of(context);
  final note = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _SosDialog(),
  );
  if (note == null) return;
  final sent = await controller.sendSos(note);
  messenger.showSnackBar(SnackBar(
    backgroundColor: kDanger,
    duration: const Duration(seconds: 8),
    content: Text(sent == 0
        ? 'SOS saved but NOT sent yet: no phones connected. It goes out '
            'automatically as soon as one connects. Move toward people.'
        : 'SOS handed to $sent nearby phone(s). Delivery is not confirmed.'),
  ));
}

class _SosDialog extends StatefulWidget {
  const _SosDialog();

  @override
  State<_SosDialog> createState() => _SosDialogState();
}

class _SosDialogState extends State<_SosDialog> {
  final TextEditingController _note = TextEditingController();
  double _slide = 0;
  int? _countdown;
  Timer? _timer;

  void _arm() {
    HapticFeedback.heavyImpact();
    setState(() => _countdown = 3);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdown! > 1) {
        HapticFeedback.heavyImpact();
        setState(() => _countdown = _countdown! - 1);
      } else {
        timer.cancel();
        // An incoming SOS alert may be stacked above this dialog, so close
        // this route specifically.
        final route = ModalRoute.of(context)!;
        final navigator = Navigator.of(context);
        navigator.popUntil((r) => r == route);
        navigator.pop(_note.text.trim());
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        backgroundColor: const Color(0xFF2A070B),
        icon: const Icon(Icons.warning_amber_rounded, color: kDanger, size: 56),
        title: const Text('EMERGENCY SOS'),
        content: _countdown != null
            ? Text('Sending in $_countdown',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 28, color: kDanger))
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _note,
                    maxLength: 200,
                    decoration: const InputDecoration(
                        hintText: 'Where are you? What happened?'),
                  ),
                  const Text('Slide fully right to send'),
                  Slider(
                    value: _slide,
                    activeColor: kDanger,
                    // Dragging only: a tap on the far end must not trigger it.
                    allowedInteraction: SliderInteraction.slideThumb,
                    onChanged: (v) => setState(() => _slide = v),
                    onChangeEnd: (v) {
                      if (v >= 0.95) {
                        _arm();
                      } else {
                        setState(() => _slide = 0);
                      }
                    },
                  ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () {
              _timer?.cancel();
              Navigator.of(context).pop();
            },
            child: const Text('CANCEL'),
          ),
        ],
      );
}

/// Full-attention alert for an SOS from another phone.
Future<void> showIncomingSos(BuildContext context, ChatMessage message) {
  final p = message.packet;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      backgroundColor: kDanger,
      icon: const Icon(Icons.sos, size: 64, color: Colors.white),
      title: Text('SOS from ${p.senderName}',
          style: const TextStyle(color: Colors.white)),
      content: Text('${p.content}\n\n${p.hopCount + 1} hop(s) away',
          style: const TextStyle(color: Colors.white, fontSize: 18)),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: Colors.white, foregroundColor: kDanger),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('ACKNOWLEDGE'),
        ),
      ],
    ),
  );
}
