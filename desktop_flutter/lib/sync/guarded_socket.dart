import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A [Socket] that forwards everything, counting the bytes read until the
/// session is [keyed]: before that the peer is anyone on the LAN, and
/// dart:io's WebSocket has no frame-size limit (v0.4.2's `ws` capped frames
/// at 100 MiB). Past [limit] the socket is destroyed (plan 5 Call 2).
class GuardedSocket extends Stream<Uint8List> implements Socket {
  GuardedSocket(this._inner, {required this.limit, required this.onOverLimit});
  final Socket _inner;
  final int limit;
  final void Function() onOverLimit;
  bool keyed = false;
  int _read = 0;

  /// Bytes the socket has taken to write: the socket pulls only as the OS
  /// accepts them, so this is the real backpressure signal (dart:io's
  /// WebSocket buffers without limit before it).
  void Function(int bytes)? onWritten;

  /// Bytes read before the session was keyed.
  int get bytesBeforeKey => _read;

  @override
  StreamSubscription<Uint8List> listen(void Function(Uint8List event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    late final StreamSubscription<Uint8List> sub;
    sub = _inner.listen((data) {
      if (!keyed) {
        _read += data.length;
        if (_read > limit) {
          onOverLimit();
          _inner.destroy();
          return;
        }
      }
      onData?.call(data);
    }, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
    return sub;
  }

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
  void destroy() => _inner.destroy();
  @override
  bool setOption(SocketOption option, bool enabled) => _inner.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);
}
