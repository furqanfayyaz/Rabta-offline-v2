import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/models/mesh_models.dart';

void main() {
  MeshPacket sample() => MeshPacket.create(
      senderId: 'a', senderName: 'A', type: PacketType.text, content: 'hi');

  test('packet survives a JSON round trip', () {
    final p = sample();
    final q = MeshPacket.fromJson(
        jsonDecode(p.encode()) as Map<String, dynamic>);
    expect(q.packetId, p.packetId);
    expect(q.content, 'hi');
    expect(q.ttl, 3);
  });

  test('ttl limits a packet to three links', () {
    final second = sample().relayed()!;
    final third = second.relayed()!;
    expect((second.ttl, second.hopCount), (2, 1));
    expect((third.ttl, third.hopCount), (1, 2));
    expect(third.relayed(), isNull);
  });

  test('path-like packet ids are rejected', () {
    final json = sample().toJson()..['packetId'] = '../../evil';
    expect(() => MeshPacket.fromJson(json), throwsFormatException);
  });

  test('direct messages keep their recipient and retries are distinct', () {
    final p = MeshPacket.create(
        senderId: 'a',
        senderName: 'A',
        type: PacketType.text,
        content: 'hi',
        recipientId: 'b');
    final q = MeshPacket.fromJson(jsonDecode(p.encode()) as Map<String, dynamic>);
    expect(q.recipientId, 'b');
    expect(q.isDirect, isTrue);
    expect(p.copyWith(retry: 1).seenKey == p.seenKey, isFalse);
  });

  test('an ack must name a packet id', () {
    final json = sample().toJson()
      ..['type'] = 'ack'
      ..['content'] = 'not-a-uuid';
    expect(() => MeshPacket.fromJson(json), throwsFormatException);
  });
}
