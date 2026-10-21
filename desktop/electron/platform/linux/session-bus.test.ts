import { describe, expect, it } from 'vitest';
import { netOnlyAddress } from './session-bus';

describe('netOnlyAddress', () => {
  it('maps unix path / abstract addresses to net sockets (no usocket)', () => {
    expect(netOnlyAddress('unix:path=/run/user/1000/bus')).toBe('unix:socket=/run/user/1000/bus');
    expect(netOnlyAddress('unix:abstract=/tmp/dbus-XYZ,guid=abc')).toBe('unix:socket=\0/tmp/dbus-XYZ');
    expect(netOnlyAddress('unix:path=/a;tcp:host=localhost,port=1')).toBe('unix:socket=/a;tcp:host=localhost,port=1');
  });
  it('leaves non-unix and empty addresses alone', () => {
    expect(netOnlyAddress('tcp:host=127.0.0.1,port=7000')).toBe('tcp:host=127.0.0.1,port=7000');
    expect(netOnlyAddress(undefined)).toBeUndefined();
  });
});
