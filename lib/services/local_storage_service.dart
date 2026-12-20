import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mesh_models.dart';

class LocalStorageService {
  static const int maxMessages = 300;

  late final SharedPreferences _prefs;
  late final File _historyFile;
  late final Directory audioDir;
  late final String secureStatePath;
  Future<void> _writeQueue = Future<void>.value();

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final docs = await getApplicationDocumentsDirectory();
    secureStatePath = '${docs.path}/rabta_secure_messages_v1.json';
    _historyFile = File('${docs.path}/rabta_history.json');
    audioDir = Directory('${docs.path}/audio');
    await audioDir.create(recursive: true);
    if (_prefs.getString('nodeId') == null) {
      await _prefs.setString('nodeId', newUuid());
    }
  }

  String get nodeId => _prefs.getString('nodeId')!;
  String? get callsign => _prefs.getString('callsign');
  bool get autoSpeaker => _prefs.getBool('autoSpeaker') ?? true;

  bool get identityExpected => _prefs.getBool('e2eeIdentityCreated') ?? false;

  Future<void> markIdentityCreated() async {
    if (!await _prefs.setBool('e2eeIdentityCreated', true)) {
      throw StateError('Could not save the secure identity marker');
    }
  }

  /// Speech language: '' (auto-detect), 'ur' or 'en'.
  String get transcribeLanguage => _prefs.getString('transcribeLanguage') ?? '';
  bool get autoTranscribe => _prefs.getBool('autoTranscribe') ?? true;

  Future<void> saveTranscribeLanguage(String value) =>
      _prefs.setString('transcribeLanguage', value);

  Future<void> saveAutoTranscribe(bool value) =>
      _prefs.setBool('autoTranscribe', value);

  Map<String, Contact> loadContacts() {
    final raw = _prefs.getString('contacts');
    final contacts = <String, Contact>{};
    if (raw == null) return contacts;
    try {
      for (final item in jsonDecode(raw) as List) {
        final c = Contact.fromJson(item as Map<String, dynamic>);
        contacts[c.nodeId] = c;
      }
    } catch (_) {
      // A damaged list just starts again; contacts are re-learned on contact.
    }
    return contacts;
  }

  Future<void> saveContacts(Iterable<Contact> contacts) => _prefs.setString(
    'contacts',
    jsonEncode(contacts.map((c) => c.toJson()).toList()),
  );

  Future<void> saveCallsign(String value) =>
      _prefs.setString('callsign', value);

  Future<void> saveAutoSpeaker(bool value) =>
      _prefs.setBool('autoSpeaker', value);

  String audioPathFor(String packetId) => '${audioDir.path}/$packetId.m4a';

  Future<List<ChatMessage>> loadHistory() async {
    if (!await _historyFile.exists()) return [];
    try {
      final raw = jsonDecode(await _historyFile.readAsString()) as List;
      final messages = <ChatMessage>[];
      for (final item in raw) {
        try {
          final message = ChatMessage.fromJson(item as Map<String, dynamic>);
          if (!message.packet.isSecure) messages.add(message);
        } catch (_) {
          // Skip a damaged entry and keep the rest.
        }
      }
      return messages;
    } catch (_) {
      // Keep the unreadable file for recovery instead of overwriting it.
      await _historyFile.rename('${_historyFile.path}.corrupt');
      return [];
    }
  }

  /// Writes are serialised and atomic (temp file, then rename).
  Future<void> saveHistory(List<ChatMessage> messages) {
    // Secure messages use their own durable, ciphertext-only state store.
    final data = jsonEncode(
      messages.where((m) => !m.packet.isSecure).map((m) => m.toJson()).toList(),
    );
    return _writeQueue = _writeQueue.then((_) async {
      try {
        final tmp = File('${_historyFile.path}.tmp');
        await tmp.writeAsString(data, flush: true);
        await tmp.rename(_historyFile.path);
      } catch (_) {
        // Storage full or unavailable; the next save retries.
      }
    });
  }

  Future<void> deleteAudio(String? path) async {
    if (path == null) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }
}
