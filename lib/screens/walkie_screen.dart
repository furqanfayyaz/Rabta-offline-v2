import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../models/mesh_models.dart';
import '../theme.dart';
import 'identity_screen.dart';

class WalkieScreen extends StatefulWidget {
  const WalkieScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<WalkieScreen> createState() => _WalkieScreenState();
}

class _WalkieScreenState extends State<WalkieScreen> {
  final TextEditingController _text = TextEditingController();
  bool _sending = false;

  AppController get c => widget.controller;

  String get _targetName =>
      c.activeChat == null ? 'everyone' : c.nameOf(c.activeChat!);

  bool get _canSendText =>
      !_sending && (c.activeChat == null || c.isVerified(c.activeChat!));

  void _openIdentity() {
    final contactId = c.activeChat;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IdentityScreen(controller: c, contactId: contactId),
      ),
    );
  }

  void _report(int? sent) {
    if (sent == 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Saved. It will be sent automatically when a phone connects.',
          ),
        ),
      );
    }
  }

  Future<void> _sendText() async {
    if (!_canSendText) return;
    final composed = _text.text;
    final text = _text.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      final sent = await c.sendText(text);
      if (!mounted) return;
      // Do not discard a draft if encryption or durable saving fails.
      if (_text.text == composed) _text.clear();
      _report(sent);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Message could not be sent. Your draft is kept. '
            'Check identity verification and storage, then try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _press() async {
    if (c.audio.busy) return;
    HapticFeedback.mediumImpact();
    final ok = await c.startTalking();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start the microphone.')),
      );
    }
  }

  Future<void> _release() async => _report(await c.stopTalking());

  Future<void> _transcribe(ChatMessage m) async {
    await c.transcribeMessage(m);
    if (m.transcript == null && c.transcriber.problem != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(c.transcriber.problem!)));
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Shrink the PTT panel while the keyboard is open.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.audio, c.mesh, c.transcriber]),
      builder: (context, _) {
        final items = c.conversation(c.activeChat).reversed.toList();
        return Column(
          children: [
            _chatChips(),
            _optionsRow(),
            _banner(),
            Expanded(
              child: items.isEmpty
                  ? const Center(child: Text('No messages yet'))
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: items.length,
                      itemBuilder: (_, i) => _bubble(items[i]),
                    ),
            ),
            if (!typing) _pttPanel(),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      enabled: !_sending,
                      maxLength: 500,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendText(),
                      decoration: InputDecoration(
                        hintText: 'Message $_targetName',
                        counterText: '',
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _canSendText
                        ? 'Send text'
                        : 'Verify this contact before sending text',
                    onPressed: _canSendText ? _sendText : null,
                    icon: Icon(
                      Icons.send,
                      color: _canSendText ? kEmerald : Colors.grey,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _chatChips() {
    Widget chip({
      required String label,
      required IconData icon,
      required bool selected,
      required int unread,
      required VoidCallback onTap,
      Color? dot,
    }) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Badge(
        isLabelVisible: unread > 0,
        label: Text('$unread'),
        child: ChoiceChip(
          avatar: Icon(icon, size: 16, color: dot),
          label: Text(label),
          selected: selected,
          onSelected: (_) => onTap(),
        ),
      ),
    );

    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
        children: [
          chip(
            label: 'Open frequency',
            icon: Icons.cell_tower,
            selected: c.activeChat == null,
            unread: c.unread[AppController.openKey] ?? 0,
            onTap: () => c.selectChat(null),
          ),
          for (final contact in c.sortedContacts)
            chip(
              label: contact.name,
              icon: Icons.circle,
              dot: c.isOnline(contact.nodeId) ? kEmerald : Colors.grey,
              selected: c.activeChat == contact.nodeId,
              unread: c.unread[contact.nodeId] ?? 0,
              onTap: () => c.selectChat(contact.nodeId),
            ),
        ],
      ),
    );
  }

  Widget _optionsRow() {
    final lang = c.transcriber.language;
    return Row(
      children: [
        Expanded(
          child: SwitchListTile(
            dense: true,
            title: const Text('Auto-Speaker radio mode'),
            value: c.autoSpeaker,
            onChanged: c.toggleAutoSpeaker,
          ),
        ),
        IconButton(
          key: const Key('open-identity'),
          tooltip: 'Verify text identities',
          onPressed: _openIdentity,
          icon: const Icon(Icons.verified_user_outlined, color: kEmerald),
        ),
        PopupMenuButton<String>(
          tooltip: 'Voice-to-text settings',
          icon: const Icon(Icons.subtitles_outlined, color: kEmerald),
          onSelected: (v) {
            if (v == 'auto') {
              c.setAutoTranscribe(!c.autoTranscribe);
            } else {
              c.setTranscribeLanguage(v.substring(5));
            }
          },
          itemBuilder: (_) => [
            CheckedPopupMenuItem(
              value: 'auto',
              checked: c.autoTranscribe,
              child: const Text('Transcribe incoming voice'),
            ),
            const PopupMenuDivider(),
            CheckedPopupMenuItem(
              value: 'lang:',
              checked: lang == '',
              child: const Text('Language: auto-detect'),
            ),
            CheckedPopupMenuItem(
              value: 'lang:ur',
              checked: lang == 'ur',
              child: const Text('Language: Urdu / Roman Urdu'),
            ),
            CheckedPopupMenuItem(
              value: 'lang:en',
              checked: lang == 'en',
              child: const Text('Language: English'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _banner() {
    final id = c.activeChat;
    String text;
    Color color = kAmber;
    if (id != null) {
      if (!c.isVerified(id)) {
        text =
            'Verify ${c.nameOf(id)} in person to enable encrypted text. '
            'Voice is not end-to-end encrypted.';
      } else if (c.isOnline(id)) {
        text =
            'Direct text to ${c.nameOf(id)} is end-to-end encrypted. '
            'Voice is not end-to-end encrypted.';
        color = kEmerald;
      } else {
        text =
            'Verified encrypted text to ${c.nameOf(id)} will wait '
            'until a route is available. Voice is not end-to-end encrypted.';
      }
    } else {
      text = 'Open frequency, voice and SOS are not end-to-end encrypted.';
    }
    return Container(
      width: double.infinity,
      color: color.withValues(alpha: 0.12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: TextStyle(color: color, fontSize: 12)),
          if (id != null && !c.isVerified(id))
            TextButton.icon(
              onPressed: _openIdentity,
              icon: const Icon(Icons.verified_user_outlined, size: 16),
              label: const Text('Verify contact'),
            ),
          if (c.securityProblem != null)
            const Text(
              'Encrypted text needs attention. Open identity verification '
              'and check secure storage.',
              style: TextStyle(color: kAmber, fontSize: 12),
            ),
          if (c.transcriber.available == false && c.transcriber.problem != null)
            Text(
              c.transcriber.problem!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: kAmber, fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget _pttPanel() {
    final live = c.audio.isRecording;
    final color = live ? kDanger : kEmerald;
    return Column(
      children: [
        SizedBox(
          height: 36,
          width: double.infinity,
          child: live ? CustomPaint(painter: _Wave(c.audio.levels)) : null,
        ),
        // Raw pointer events: no long-press delay, and release always fires.
        Listener(
          onPointerDown: (_) => _press(),
          onPointerUp: (_) => _release(),
          onPointerCancel: (_) => _release(),
          child: Semantics(
            button: true,
            label: 'Hold to talk',
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: live ? 128 : 116,
              height: live ? 128 : 116,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.15),
                border: Border.all(color: color, width: 4),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.5),
                    blurRadius: live ? 32 : 14,
                  ),
                ],
              ),
              child: Icon(Icons.mic, size: 52, color: color),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          live
              ? 'ON AIR to $_targetName  ${c.audio.elapsed.inSeconds}s / 30s'
              : 'HOLD TO TALK to $_targetName',
          style: TextStyle(color: color, fontWeight: FontWeight.bold),
        ),
        const Text(
          'Voice is not end-to-end encrypted',
          style: TextStyle(fontSize: 11, color: kAmber),
        ),
      ],
    );
  }

  Widget _statusLabel(ChatMessage m) {
    if (m.packet.type == PacketType.text &&
        m.packet.isDirect &&
        m.status != MessageStatus.delivered) {
      return const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Text(
          'Legacy text — compose again after verification',
          style: TextStyle(fontSize: 11, color: kAmber),
        ),
      );
    }
    final (IconData icon, Color color, String label) = switch (m.status) {
      MessageStatus.queued => (
        Icons.schedule,
        kAmber,
        'Saved, waiting for a connection',
      ),
      MessageStatus.sent => (
        Icons.done,
        Colors.white70,
        m.packet.isDirect && m.packet.type != PacketType.sos
            ? 'Sent, not yet confirmed'
            : 'Sent',
      ),
      MessageStatus.delivered => (
        Icons.done_all,
        kEmerald,
        m.packet.type == PacketType.secureText
            ? 'Delivered · authenticated receipt'
            : 'Delivered',
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, style: TextStyle(fontSize: 11, color: color)),
          ),
        ],
      ),
    );
  }

  Widget _transcript(ChatMessage m) {
    final id = m.packet.packetId;
    final text = m.transcript;
    if (text != null) {
      if (text.isEmpty) {
        return const Text(
          '(no speech detected)',
          style: TextStyle(fontStyle: FontStyle.italic, color: Colors.grey),
        );
      }
      final raw = m.transcriptRaw;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          if (raw != null && raw != text)
            Text(raw, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        ],
      );
    }
    if (c.transcribing.contains(id)) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(
            c.transcriber.preparing
                ? 'Preparing speech model (first time only)...'
                : 'Transcribing...',
          ),
        ],
      );
    }
    if (m.audioPath == null) return const SizedBox.shrink();
    return TextButton.icon(
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 32),
      ),
      onPressed: () => _transcribe(m),
      icon: const Icon(Icons.subtitles_outlined, size: 16),
      label: const Text('Transcribe'),
    );
  }

  Widget _bubble(ChatMessage m) {
    final p = m.packet;
    final sos = p.type == PacketType.sos;
    final time = TimeOfDay.fromDateTime(
      DateTime.fromMillisecondsSinceEpoch(p.timestamp),
    ).format(context);
    final relay = m.mine || p.hopCount == 0 ? '' : ' · ${p.hopCount + 1} hops';

    Widget body;
    if (p.type == PacketType.voice) {
      final playing = c.audio.playingId == p.packetId;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(
                  playing ? Icons.stop_circle : Icons.play_circle,
                  color: kEmerald,
                  size: 32,
                ),
                onPressed: m.audioPath == null
                    ? null
                    : () => c.audio.togglePlayback(p.packetId, m.audioPath!),
              ),
              Text('Voice note · ${(m.durationMs / 1000).toStringAsFixed(1)}s'),
            ],
          ),
          _transcript(m),
        ],
      );
    } else {
      body = Text(sos ? 'SOS: ${m.displayContent}' : m.displayContent);
    }

    return Align(
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: sos
              ? kDanger.withValues(alpha: 0.25)
              : (m.mine ? kEmeraldDim.withValues(alpha: 0.4) : kPanel),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: sos ? kDanger : kEmeraldDim),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${m.mine ? 'You' : p.senderName} · $time$relay',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            body,
            Text(
              p.type == PacketType.secureText
                  ? 'End-to-end encrypted text'
                  : 'Not end-to-end encrypted',
              style: TextStyle(
                fontSize: 10,
                color: p.type == PacketType.secureText ? kEmerald : kAmber,
              ),
            ),
            if (m.mine) _statusLabel(m),
          ],
        ),
      ),
    );
  }
}

class _Wave extends CustomPainter {
  _Wave(this.levels);
  final List<double> levels;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = kDanger
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final step = size.width / 40;
    for (var i = 0; i < levels.length; i++) {
      final x = size.width - (levels.length - i) * step + step / 2;
      final h = levels[i] * size.height / 2;
      canvas.drawLine(
        Offset(x, size.height / 2 - h),
        Offset(x, size.height / 2 + h),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Wave old) => true;
}
