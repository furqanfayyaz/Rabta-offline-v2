import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';

typedef IdentityPreview = ({
  String nodeId,
  String fingerprint,
  bool keyChanged,
});

/// Public-key exchange and in-person verification. No network lookup is used.
class IdentityScreen extends StatelessWidget {
  const IdentityScreen({super.key, required this.controller, this.contactId});

  final AppController controller;
  final String? contactId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Verify text identities')),
    body: ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final bundle = controller.myIdentityBundle;
        final fingerprint = controller.myIdentityFingerprint;
        final nodeId = contactId;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Meet in person and verify each other before sending '
                'encrypted direct text. A callsign alone does not identify '
                'a phone. Each person must complete verification.',
              ),
              const SizedBox(height: 16),
              Text(
                'My public identity',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (bundle == null || fingerprint == null)
                const Text(
                  'Identity storage is unavailable. Encrypted text is '
                  'blocked until it is restored.',
                )
              else ...[
                Text(controller.callsign),
                const Text('Full SHA-256 fingerprint'),
                SelectableText(
                  _groupFingerprint(fingerprint),
                  key: const Key('my-identity-fingerprint'),
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy public identity'),
                  onPressed: () async {
                    try {
                      await Clipboard.setData(ClipboardData(text: bundle));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Public identity copied. '
                            'Share it with the other phone offline.',
                          ),
                        ),
                      );
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not copy. Open “Show public '
                            'identity bundle” to select the text manually.',
                          ),
                        ),
                      );
                    }
                  },
                ),
                ExpansionTile(
                  title: const Text('Show public identity bundle'),
                  children: [SelectableText(bundle)],
                ),
              ],
              const Divider(height: 32),
              if (nodeId == null)
                const Text(
                  'Select a contact in Walkie, then open Verify text '
                  'identities to import that person’s public identity.',
                )
              else
                IdentityVerificationPanel(
                  key: ValueKey(nodeId),
                  nodeId: nodeId,
                  contactName: controller.nameOf(nodeId),
                  verified: controller.isVerified(nodeId),
                  available: bundle != null,
                  inspect: (text) =>
                      controller.inspectIdentityBundle(text, nodeId),
                  verify: (text, fingerprint) => controller
                      .verifyContactIdentity(text, fingerprint, nodeId),
                  forget: () => controller.forgetContactIdentity(nodeId),
                ),
              const SizedBox(height: 16),
              const Text(
                'This prototype encrypts verified direct text only. '
                'Voice, open-frequency messages and SOS are not '
                'end-to-end encrypted.',
              ),
            ],
          ),
        );
      },
    ),
  );
}

String _groupFingerprint(String fingerprint) =>
    RegExp(r'.{1,4}')
        .allMatches(fingerprint.toUpperCase())
        .map((part) => part.group(0))
        .join(' ');

/// The verification interaction is separate from native key storage so it can
/// be tested with fake callbacks. The service repeats every identity check.
class IdentityVerificationPanel extends StatefulWidget {
  const IdentityVerificationPanel({
    super.key,
    required this.nodeId,
    required this.contactName,
    required this.verified,
    required this.inspect,
    required this.verify,
    required this.forget,
    this.available = true,
  });

  final String nodeId;
  final String contactName;
  final bool verified;
  final bool available;
  final Future<IdentityPreview> Function(String bundle) inspect;
  final Future<void> Function(String bundle, String fingerprint) verify;
  final Future<void> Function() forget;

  @override
  State<IdentityVerificationPanel> createState() =>
      _IdentityVerificationPanelState();
}

class _IdentityVerificationPanelState extends State<IdentityVerificationPanel> {
  final _bundle = TextEditingController();
  final _fingerprint = TextEditingController();
  IdentityPreview? _preview;
  String? _inspectedBundle;
  String? _message;
  bool _comparedInPerson = false;
  bool _busy = false;

  String get _enteredFingerprint =>
      _fingerprint.text.replaceAll(RegExp(r'\s'), '').toLowerCase();

  bool get _canVerify =>
      widget.available &&
      !_busy &&
      _preview != null &&
      !_preview!.keyChanged &&
      _comparedInPerson &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(_enteredFingerprint);

  void _changedBundle(String _) {
    setState(() {
      _preview = null;
      _inspectedBundle = null;
      _fingerprint.clear();
      _comparedInPerson = false;
      _message = null;
    });
  }

  Future<void> _inspect() async {
    final text = _bundle.text.trim();
    if (text.isEmpty || _busy || !widget.available) return;
    setState(() {
      _busy = true;
      _preview = null;
      _inspectedBundle = null;
      _fingerprint.clear();
      _comparedInPerson = false;
      _message = null;
    });
    try {
      final result = await widget.inspect(text);
      if (!mounted) return;
      if (result.nodeId != widget.nodeId) {
        throw const FormatException('Different contact');
      }
      setState(() {
        _preview = result;
        _inspectedBundle = text;
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _message =
            'Cannot read this identity for the selected contact. Ask the other '
            'person to share their complete public identity again.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (!_canVerify) return;
    final entered = _enteredFingerprint;
    if (entered != _preview!.fingerprint.toLowerCase()) {
      setState(
        () => _message =
            'Fingerprints do not match. Do not verify this identity.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.verify(_inspectedBundle!, entered);
      if (!mounted) return;
      setState(() {
        _preview = null;
        _inspectedBundle = null;
        _bundle.clear();
        _fingerprint.clear();
        _comparedInPerson = false;
        _message =
            'Identity verified. Ask the other person to verify '
            'your identity too.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _message =
            'Verification was not saved. Check the fingerprint and secure '
            'storage, then try again. Existing keys were not replaced.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forget verified identity?'),
        content: const Text(
          'Encrypted text to this contact will be blocked. Old encrypted '
          'history may be unavailable. Verify the new full fingerprint in '
          'person before messaging this contact again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep identity'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget identity'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.forget();
      if (!mounted) return;
      setState(() {
        _preview = null;
        _inspectedBundle = null;
        _fingerprint.clear();
        _comparedInPerson = false;
        _message =
            'Verified identity removed. Inspect and verify the new '
            'public identity in person.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _message = 'Could not remove the identity from secure storage.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _bundle.dispose();
    _fingerprint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Verify ${widget.contactName}',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      Text(
        'Node: ${widget.nodeId}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      Text(
        widget.verified
            ? 'A verified identity is saved for this contact.'
            : 'Direct text is blocked until this identity is verified.',
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('identity-bundle-input'),
        controller: _bundle,
        enabled: widget.available && !_busy,
        maxLength: 4096,
        maxLines: 4,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: _changedBundle,
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          labelText: 'Other phone’s public identity bundle',
          helperText: 'Transfer the bundle offline, then paste it here.',
          helperMaxLines: 2,
        ),
      ),
      OutlinedButton(
        key: const Key('inspect-identity'),
        onPressed: widget.available && !_busy ? _inspect : null,
        child: const Text('Inspect identity'),
      ),
      if (_preview case final preview?) ...[
        const SizedBox(height: 12),
        const Text('Fingerprint of the imported identity'),
        SelectableText(
          _groupFingerprint(preview.fingerprint),
          key: const Key('imported-fingerprint'),
          style: const TextStyle(fontFamily: 'monospace'),
        ),
        if (preview.keyChanged)
          const Text(
            'The identity differs from the saved verified keys. It has '
            'not been replaced. Confirm the change in person, forget '
            'the old identity explicitly, and verify again.',
            key: Key('identity-key-changed'),
          )
        else ...[
          const SizedBox(height: 12),
          const Text(
            'Read the full fingerprint from “My public identity” on the '
            'other phone. Enter that value below. Do not copy it from '
            'the imported bundle on this phone.',
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('fingerprint-input'),
            controller: _fingerprint,
            enabled: !_busy,
            maxLength: 95,
            maxLines: 2,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() => _message = null),
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Full fingerprint from the other phone',
              helperText: 'All 64 hexadecimal characters; spaces allowed.',
              helperMaxLines: 2,
            ),
          ),
          CheckboxListTile(
            key: const Key('compare-in-person'),
            value: _comparedInPerson,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            onChanged: _busy
                ? null
                : (value) => setState(() => _comparedInPerson = value ?? false),
            title: const Text(
              'I compared the full fingerprint with the other phone '
              'in person.',
            ),
          ),
          FilledButton.icon(
            key: const Key('verify-identity'),
            onPressed: _canVerify ? _verify : null,
            icon: const Icon(Icons.verified_user_outlined),
            label: const Text('Verify and save identity'),
          ),
        ],
      ],
      if (widget.verified)
        TextButton(
          key: const Key('forget-identity'),
          onPressed: _busy || !widget.available ? null : _forget,
          child: const Text('Forget verified identity'),
        ),
      if (_busy)
        const Padding(
          padding: EdgeInsets.all(8),
          child: LinearProgressIndicator(),
        ),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            _message!,
            key: const Key('verification-message'),
            semanticsLabel: _message,
          ),
        ),
    ],
  );
}
