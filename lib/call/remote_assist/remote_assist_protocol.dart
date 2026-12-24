//
//  remote_assist_protocol.dart
//
//  The messages two Mithka clients exchange over a call's end-to-end encrypted
//  data channel. Other Telegram apps ignore the type, and nothing is sent until
//  someone asks for remote assistance.
//
//  Everything here arrives from the peer, so parsing is strict: a message that
//  is not exactly what it should be is dropped.
//

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const _type = 'MithkaRemote';
const _version = 1;
const _maximumLength = 16 * 1024;
const _maximumBatch = 256;
const remoteAssistCoordinateScale = 65535;
final _idPattern = RegExp(r'^[0-9a-f]{32}$');

String newRemoteAssistId([Random? random]) => _hex(randomBytes(16, random));

Uint8List randomBytes(int length, [Random? random]) {
  final source = random ?? Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => source.nextInt(256)));
}

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

/// Which way the request points.
enum RemoteAssistMode {
  /// "Let me control your computer."
  control,

  /// "Please control mine."
  invite,
}

enum RemoteAssistDecline { refused, busy, unsupported, permission, timeout }

sealed class RemoteAssistMessage {
  const RemoteAssistMessage(this.id);

  /// The session both sides mean. Messages for any other are ignored.
  final String id;

  String get _op;
  Map<String, Object?> get _body => const {};

  Uint8List encode() => utf8.encode(
    jsonEncode({'@type': _type, 'v': _version, 'op': _op, 'id': id, ..._body}),
  );

  static RemoteAssistMessage? parse(Uint8List data) {
    if (data.isEmpty || data.length > _maximumLength) return null;
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(data));
    } on FormatException {
      return null;
    }
    if (json is! Map<String, dynamic> ||
        json['@type'] != _type ||
        json['v'] != _version) {
      return null;
    }
    final id = json['id'];
    if (id is! String || !_idPattern.hasMatch(id)) return null;
    switch (json['op']) {
      case 'request':
        final mode = RemoteAssistMode.values.asNameMap()[json['mode']];
        final nonce = _bytes(json['nonce'], 32);
        if (mode == null || nonce == null) return null;
        return RemoteAssistRequest(id, mode: mode, nonce: nonce);
      case 'ack':
        return RemoteAssistAck(id);
      case 'challenge':
        final salt = _bytes(json['salt'], 16);
        final nonce = _bytes(json['nonce'], 32);
        final iterations = json['iterations'];
        if (salt == null ||
            nonce == null ||
            iterations is! int ||
            iterations < 1 ||
            iterations > RemoteAssistSecret.maximumIterations) {
          return null;
        }
        return RemoteAssistChallenge(
          id,
          salt: salt,
          nonce: nonce,
          iterations: iterations,
        );
      case 'auth':
        final proof = _bytes(json['proof'], 32);
        return proof == null ? null : RemoteAssistAuth(id, proof);
      case 'denied':
        final left = json['left'];
        if (left is! int || left < 0 || left > 100) return null;
        return RemoteAssistDenied(id, attemptsLeft: left);
      case 'accept':
        return RemoteAssistAccept(id);
      case 'approve':
        final control = json['control'];
        return control is bool
            ? RemoteAssistApprove(id, control: control)
            : null;
      case 'decline':
        final reason = RemoteAssistDecline.values.asNameMap()[json['reason']];
        return reason == null ? null : RemoteAssistDeclined(id, reason);
      case 'control':
        final enabled = json['on'];
        return enabled is bool ? RemoteAssistControlState(id, enabled) : null;
      case 'input':
        final events = _events(json['e']);
        return events == null ? null : RemoteAssistInput(id, events);
      case 'stop':
        return RemoteAssistStop(id);
      default:
        return null;
    }
  }

  static Uint8List? _bytes(Object? source, int length) {
    if (source is! String || source.length > length * 2) return null;
    try {
      final bytes = base64.decode(source);
      return bytes.length == length ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  static List<RemoteInputEvent>? _events(Object? source) {
    if (source is! List || source.isEmpty || source.length > _maximumBatch) {
      return null;
    }
    final events = <RemoteInputEvent>[];
    for (final item in source) {
      final event = RemoteInputEvent.tryParse(item);
      // One bad entry spoils the batch: order is what makes it meaningful.
      if (event == null) return null;
      events.add(event);
    }
    return events;
  }
}

class RemoteAssistRequest extends RemoteAssistMessage {
  const RemoteAssistRequest(
    super.id, {
    required this.mode,
    required this.nonce,
  });
  final RemoteAssistMode mode;
  final Uint8List nonce;
  @override
  String get _op => 'request';
  @override
  Map<String, Object?> get _body => {
    'mode': mode.name,
    'nonce': base64.encode(nonce),
  };
}

/// The request arrived and someone is being asked.
class RemoteAssistAck extends RemoteAssistMessage {
  const RemoteAssistAck(super.id);
  @override
  String get _op => 'ack';
}

/// Someone is being asked, and a password would answer for them.
class RemoteAssistChallenge extends RemoteAssistMessage {
  const RemoteAssistChallenge(
    super.id, {
    required this.salt,
    required this.nonce,
    required this.iterations,
  });
  final Uint8List salt;
  final Uint8List nonce;
  final int iterations;
  @override
  String get _op => 'challenge';
  @override
  Map<String, Object?> get _body => {
    'salt': base64.encode(salt),
    'nonce': base64.encode(nonce),
    'iterations': iterations,
  };
}

class RemoteAssistAuth extends RemoteAssistMessage {
  const RemoteAssistAuth(super.id, this.proof);
  final Uint8List proof;
  @override
  String get _op => 'auth';
  @override
  Map<String, Object?> get _body => {'proof': base64.encode(proof)};
}

class RemoteAssistDenied extends RemoteAssistMessage {
  const RemoteAssistDenied(super.id, {required this.attemptsLeft});
  final int attemptsLeft;
  @override
  String get _op => 'denied';
  @override
  Map<String, Object?> get _body => {'left': attemptsLeft};
}

/// The invited side agreed to take control.
class RemoteAssistAccept extends RemoteAssistMessage {
  const RemoteAssistAccept(super.id);
  @override
  String get _op => 'accept';
}

/// The controlled side is sharing its screen.
class RemoteAssistApprove extends RemoteAssistMessage {
  const RemoteAssistApprove(super.id, {required this.control});
  final bool control;
  @override
  String get _op => 'approve';
  @override
  Map<String, Object?> get _body => {'control': control};
}

class RemoteAssistDeclined extends RemoteAssistMessage {
  const RemoteAssistDeclined(super.id, this.reason);
  final RemoteAssistDecline reason;
  @override
  String get _op => 'decline';
  @override
  Map<String, Object?> get _body => {'reason': reason.name};
}

class RemoteAssistControlState extends RemoteAssistMessage {
  const RemoteAssistControlState(super.id, this.enabled);
  final bool enabled;
  @override
  String get _op => 'control';
  @override
  Map<String, Object?> get _body => {'on': enabled};
}

class RemoteAssistInput extends RemoteAssistMessage {
  const RemoteAssistInput(super.id, this.events);
  final List<RemoteInputEvent> events;
  @override
  String get _op => 'input';
  @override
  Map<String, Object?> get _body => {
    'e': [for (final event in events) event.toJson()],
  };
}

class RemoteAssistStop extends RemoteAssistMessage {
  const RemoteAssistStop(super.id);
  @override
  String get _op => 'stop';
}

/// One step of mouse or keyboard input. Positions are fractions of the shared
/// screen in 1/65535ths, so neither side needs the other's resolution.
sealed class RemoteInputEvent {
  const RemoteInputEvent();
  List<Object?> toJson();

  static RemoteInputEvent? tryParse(Object? source) {
    int? coordinate(Object? value) =>
        value is int && value >= 0 && value <= remoteAssistCoordinateScale
        ? value
        : null;
    double? scroll(Object? value) =>
        value is num && value.isFinite && value.abs() <= 10000
        ? value.toDouble()
        : null;
    switch (source) {
      case ['m', final x, final y]:
        final dx = coordinate(x);
        final dy = coordinate(y);
        return dx == null || dy == null ? null : RemotePointerMove(dx, dy);
      case ['b', final int button, final int down, final x, final y]
          when button >= 0 && button <= 4 && (down == 0 || down == 1):
        final dx = coordinate(x);
        final dy = coordinate(y);
        return dx == null || dy == null
            ? null
            : RemotePointerButton(button, down == 1, dx, dy);
      case ['w', final x, final y]:
        final dx = scroll(x);
        final dy = scroll(y);
        return dx == null || dy == null ? null : RemoteScroll(dx, dy);
      case ['k', final int usage, final int down]
          when usage > 0 && usage <= 0xffffffff && (down == 0 || down == 1):
        return RemoteKey(usage, down == 1);
      case ['r']:
        return const RemoteReleaseAll();
      default:
        return null;
    }
  }
}

class RemotePointerMove extends RemoteInputEvent {
  const RemotePointerMove(this.x, this.y);
  final int x;
  final int y;
  @override
  List<Object?> toJson() => ['m', x, y];
}

class RemotePointerButton extends RemoteInputEvent {
  const RemotePointerButton(this.button, this.down, this.x, this.y);

  /// 0 left, 1 right, 2 middle, 3 back, 4 forward.
  final int button;
  final bool down;
  final int x;
  final int y;
  @override
  List<Object?> toJson() => ['b', button, down ? 1 : 0, x, y];
}

class RemoteScroll extends RemoteInputEvent {
  const RemoteScroll(this.dx, this.dy);
  final double dx;
  final double dy;
  @override
  List<Object?> toJson() => ['w', dx, dy];
}

class RemoteKey extends RemoteInputEvent {
  const RemoteKey(this.usage, this.down);

  /// USB HID usage: the same physical key on every system.
  final int usage;
  final bool down;
  @override
  List<Object?> toJson() => ['k', usage, down ? 1 : 0];
}

/// The controller lost focus; nothing may stay pressed.
class RemoteReleaseAll extends RemoteInputEvent {
  const RemoteReleaseAll();
  @override
  List<Object?> toJson() => ['r'];
}

/// The password check. The password itself never leaves the controller's
/// computer: it proves it knows it by keying a hash over both sides' nonces and
/// this call, so a recorded proof is worthless in any other session.
abstract final class RemoteAssistSecret {
  static const minimumLength = 8;
  static const defaultIterations = 120000;
  static const maximumIterations = 1000000;

  /// PBKDF2-HMAC-SHA256, one 32-byte block. Slow by design: run it on a worker
  /// isolate.
  static Uint8List derive(String password, Uint8List salt, int iterations) {
    final hmac = Hmac(sha256, utf8.encode(password));
    var block = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final result = Uint8List.fromList(block);
    for (var i = 1; i < iterations; i++) {
      block = hmac.convert(block).bytes;
      for (var j = 0; j < result.length; j++) {
        result[j] ^= block[j];
      }
    }
    return result;
  }

  static Uint8List prove({
    required Uint8List verifier,
    required String sessionId,
    required Uint8List controllerNonce,
    required Uint8List hostNonce,
    required Uint8List callBinding,
  }) => Uint8List.fromList(
    Hmac(sha256, verifier).convert([
      ...utf8.encode('mithka remote assist 1'),
      ...utf8.encode(sessionId),
      ...controllerNonce,
      ...hostNonce,
      ...callBinding,
    ]).bytes,
  );

  /// Takes the same time wherever the first difference is.
  static bool matches(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
