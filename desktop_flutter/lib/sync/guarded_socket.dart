import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A [Socket] guarded from its first byte: it reads the HTTP request head
/// itself, at most [headLimit] bytes (dart:io's HttpServer buffered up to
/// 1 MiB of headers per connection, M5 review C1), then forwards everything,
/// counting the bytes read until the session is [keyed]: before that the
/// peer is anyone on the LAN, and dart:io's WebSocket has no frame-size limit
/// (v0.4.2's `ws` capped frames at 100 MiB). Past either limit the socket is
/// destroyed (plan 5 Call 2).
class GuardedSocket extends Stream<Uint8List> implements Socket {
  GuardedSocket(this._inner, {required this.limit, required this.onOverLimit, this.headLimit = 8192}) {
    // A socket can be listened to once: this is the only subscription, and
    // the WebSocket reads through [_out], whose pauses reach it.
    _sub = _inner.listen(_onData, onError: _onError, onDone: _finish, cancelOnError: false);
    _out
      ..onListen = _resumeAfterHead
      ..onPause = _sub.pause
      ..onResume = _sub.resume
      ..onCancel = _sub.cancel;
  }
  final Socket _inner;
  final int limit, headLimit;
  final void Function() onOverLimit;
  bool keyed = false;
  int _read = 0;
  late final StreamSubscription<Uint8List> _sub;
  final _out = StreamController<Uint8List>();
  final _headBuf = BytesBuilder();
  final _head = Completer<Uint8List?>();
  bool _pausedForHead = false, _ended = false;

  /// The request head through its blank line; null when the peer goes, it
  /// runs past [headLimit], or the socket is destroyed first.
  Future<Uint8List?> get head => _head.future;

  void _onData(Uint8List data) {
    if (_head.isCompleted) return _forward(data);
    final from = _headBuf.length < 3 ? 0 : _headBuf.length - 3;
    _headBuf.add(data);
    final bytes = _headBuf.toBytes();
    var end = -1;
    for (var i = from; i + 3 < bytes.length; i++) {
      if (bytes[i] == 13 && bytes[i + 1] == 10 && bytes[i + 2] == 13 && bytes[i + 3] == 10) {
        end = i + 4;
        break;
      }
    }
    if (end < 0 ? bytes.length > headLimit : end > headLimit) {
      onOverLimit();
      return destroy();
    }
    if (end < 0) return;
    _headBuf.clear();
    // The WebSocket listens later: until then nothing more is read.
    _sub.pause();
    _pausedForHead = true;
    _head.complete(bytes.sublist(0, end));
    // Bytes after the blank line are the first frame (sent in the same write),
    // as a copy: dart:io's frame parser reads a view's whole buffer.
    if (end < bytes.length) _forward(bytes.sublist(end));
  }

  void _forward(Uint8List data) {
    if (!keyed) {
      _read += data.length;
      if (_read > limit) {
        onOverLimit();
        destroy();
        return;
      }
    }
    if (!_out.isClosed) _out.add(data);
  }

  void _onError(Object e, StackTrace st) {
    if (!_head.isCompleted) return destroy();
    if (!_out.isClosed) _out.addError(e, st);
  }

  void _resumeAfterHead() {
    if (!_pausedForHead) return;
    _pausedForHead = false;
    _sub.resume();
  }

  /// The peer went, or we destroyed it: the head (if still awaited) is null,
  /// and the WebSocket sees its stream end, so its session closes.
  void _finish() {
    if (_ended) return;
    _ended = true;
    if (!_head.isCompleted) _head.complete(null);
    unawaited(_out.close());
  }

  /// Answers before an upgrade (400, 404, 503): written, the write side
  /// closed, and the socket destroyed shortly after either way.
  void refuse(List<int> response) {
    try {
      _inner.add(response);
      unawaited(_inner.close().catchError((_) {}));
    } catch (_) {}
    Timer(const Duration(seconds: 1), destroy);
  }

  /// Bytes the socket has taken to write: the socket pulls only as the OS
  /// accepts them, so this is the real backpressure signal (dart:io's
  /// WebSocket buffers without limit before it).
  void Function(int bytes)? onWritten;

  /// Bytes read before the session was keyed.
  int get bytesBeforeKey => _read;

  @override
  StreamSubscription<Uint8List> listen(void Function(Uint8List event)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _out.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Encoding get encoding => _inner.encoding;
  @override
  set encoding(Encoding e) => _inner.encoding = e;
  @override
  void add(List<int> data) {
    onWritten?.call(data.length);
    _inner.add(data);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) => _inner.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _inner.addStream(stream.map((b) {
        onWritten?.call(b.length);
        return b;
      }));
  @override
  Future<void> close() => _inner.close();
  @override
  Future<void> get done => _inner.done;
  @override
  Future<void> flush() => _inner.flush();
  @override
  void write(Object? object) => _inner.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => _inner.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
  @override
  InternetAddress get address => _inner.address;
  @override
  int get port => _inner.port;
  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;
  @override
  int get remotePort => _inner.remotePort;
  @override
  void destroy() {
    _inner.destroy();
    _finish();
  }
  @override
  bool setOption(SocketOption option, bool enabled) => _inner.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);
}
