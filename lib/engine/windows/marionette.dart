import 'dart:async';
import 'dart:convert';
import 'dart:io';

class MarionetteException implements Exception {
  final String error;
  final String message;
  MarionetteException(this.error, this.message);
  @override
  String toString() => 'MarionetteException($error): $message';
}

/// Client minimal du protocole Marionette v3 (pilotage de Firefox/Gecko).
class MarionetteClient {
  Socket? _sock;
  int _id = 0;
  final Map<int, Completer<dynamic>> _pending = {};
  final List<int> _buffer = [];
  bool get connected => _sock != null;
  final Completer<void> _closed = Completer<void>();
  Future<void> get onClosed => _closed.future;

  Future<void> connect({int port = 2828, Duration timeout = const Duration(seconds: 40)}) async {
    final deadline = DateTime.now().add(timeout);
    Object? lastError;
    while (DateTime.now().isBefore(deadline)) {
      try {
        _sock = await Socket.connect('127.0.0.1', port, timeout: const Duration(seconds: 2));
        _sock!.setOption(SocketOption.tcpNoDelay, true);
        _sock!.listen(_onData, onDone: _onDone, onError: (_) => _onDone(), cancelOnError: true);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return;
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    throw SocketException('Marionette injoignable sur le port $port: $lastError');
  }

  void _onDone() {
    _sock = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(MarionetteException('closed', 'Connexion Marionette fermée'));
    }
    _pending.clear();
    if (!_closed.isCompleted) _closed.complete();
  }

  void _onData(List<int> data) {
    _buffer.addAll(data);
    while (true) {
      final colon = _buffer.indexOf(0x3A);
      if (colon < 0) return;
      final len = int.tryParse(utf8.decode(_buffer.sublist(0, colon), allowMalformed: true));
      if (len == null) {
        _buffer.clear();
        return;
      }
      if (_buffer.length < colon + 1 + len) return;
      final payload = utf8.decode(_buffer.sublist(colon + 1, colon + 1 + len), allowMalformed: true);
      _buffer.removeRange(0, colon + 1 + len);
      dynamic msg;
      try {
        msg = jsonDecode(payload);
      } catch (_) {
        continue;
      }
      if (msg is List && msg.length >= 4 && msg[0] == 1) {
        final c = _pending.remove(msg[1] as int);
        if (c == null) continue;
        final err = msg[2];
        if (err != null) {
          final m = err is Map ? err : <String, dynamic>{};
          c.completeError(MarionetteException('${m['error'] ?? 'error'}', '${m['message'] ?? err}'));
        } else {
          c.complete(msg[3]);
        }
      }
    }
  }

  Future<dynamic> send(String command, [Map<String, dynamic>? params]) {
    final s = _sock;
    if (s == null) return Future.error(MarionetteException('closed', 'Marionette non connecté'));
    final id = ++_id;
    final c = Completer<dynamic>();
    _pending[id] = c;
    final body = utf8.encode(jsonEncode([0, id, command, params ?? <String, dynamic>{}]));
    s.add([...utf8.encode('${body.length}:'), ...body]);
    return c.future.timeout(const Duration(seconds: 45), onTimeout: () {
      _pending.remove(id);
      throw MarionetteException('timeout', 'Délai dépassé pour $command');
    });
  }

  Future<void> close() async {
    try {
      await _sock?.close();
    } catch (_) {}
    _sock = null;
  }
}
