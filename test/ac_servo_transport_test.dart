import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';

final _remote = DeviceIdentifier('AA:BB:CC:DD:EE:01');

Uint8List _status92() {
  final payload = ByteData(64)
    ..setUint8(0, 2)
    ..setUint16(2, 7, Endian.little)
    ..setUint32(24, 0xffffffff, Endian.little)
    ..setUint32(48, 10, Endian.little)
    ..setUint32(52, 1, Endian.little);
  return ServoMessage(
    kind: 4,
    opcode: 4,
    requestId: 0,
    boot: BigInt.one,
    token: BigInt.zero,
    payload: payload.buffer.asUint8List(),
  ).encode();
}

class _Characteristic extends BluetoothCharacteristic {
  _Characteristic(
    int suffix,
    this.capabilities,
    this.events, {
    this.raw = const [],
  }) : super(
         remoteId: _remote,
         serviceUuid: Guid(servoServiceUuid),
         characteristicUuid: Guid(
           'c0de${suffix.toRadixString(16)}-1d7a-4b2a-9d2f-000000000002',
         ),
       );

  final CharacteristicProperties capabilities;
  final List<String> events;
  final List<int> raw;
  final received = StreamController<List<int>>.broadcast(sync: true);
  bool notifying = false;
  bool simulateReadNotifyCollision = false;
  List<int>? written;
  bool? withoutResponse;

  @override
  CharacteristicProperties get properties => capabilities;
  @override
  Stream<List<int>> get onValueReceived => received.stream;

  @override
  Future<List<int>> read({int timeout = 15}) async {
    events.add('read:$uuid');
    // FBP uses the first receive event as a read response, including a notify
    // that arrives before Android's actual read callback.
    if (simulateReadNotifyCollision && notifying) {
      return ServoFragmenter.fragment(
        raw,
        messageId: 99,
        maxPacketLength: 104,
      ).single;
    }
    return List.of(raw);
  }

  @override
  Future<bool> setNotifyValue(
    bool notify, {
    int timeout = 15,
    bool forceIndications = false,
  }) async {
    events.add('notify:$uuid:$notify');
    notifying = notify;
    return true;
  }

  @override
  Future<void> write(
    List<int> value, {
    bool withoutResponse = false,
    bool allowLongWrite = false,
    int timeout = 15,
  }) async {
    events.add('write:$uuid');
    written = List.of(value);
    this.withoutResponse = withoutResponse;
  }
}

class _Service implements BluetoothService {
  _Service(this.characteristics);

  @override
  DeviceIdentifier get remoteId => _remote;
  @override
  DeviceIdentifier get deviceId => remoteId;
  @override
  Guid get serviceUuid => Guid(servoServiceUuid);
  @override
  Guid get uuid => serviceUuid;
  @override
  Guid? get primaryServiceUuid => null;
  @override
  final List<BluetoothCharacteristic> characteristics;
  @override
  bool get isPrimary => true;
  @override
  bool get isSecondary => false;
  @override
  List<BluetoothService> get includedServices => [];
  @override
  BluetoothService? get primaryService => null;
}

class _Device extends BluetoothDevice {
  _Device(this.service, {this.testMtu = 185}) : super(remoteId: _remote);

  final BluetoothService service;
  final int testMtu;
  bool connected = false;
  @override
  String get platformName => 'ECAT_TURNTABL';
  @override
  bool get isConnected => connected;
  @override
  Stream<BluetoothConnectionState> get connectionState => Stream.value(
    connected
        ? BluetoothConnectionState.connected
        : BluetoothConnectionState.disconnected,
  );
  @override
  Stream<void> get onServicesReset => const Stream.empty();
  @override
  int get mtuNow => testMtu;

  @override
  Future<void> connect({
    required License license,
    Duration timeout = const Duration(seconds: 35),
    int? mtu = 512,
    bool autoConnect = false,
  }) async {
    connected = true;
  }

  @override
  Future<List<BluetoothService>> discoverServices({
    bool subscribeToServicesChanged = true,
    int timeout = 15,
  }) async => [service];

  @override
  Future<void> disconnect({
    int timeout = 35,
    bool queue = true,
    int androidDelay = 2000,
  }) async {
    connected = false;
  }
}

class _Fixture {
  _Fixture({
    bool notifySupported = true,
    bool indicateSupported = false,
    bool telemetrySupported = false,
    bool telemetryNotify = true,
    int mtu = 185,
  }) {
    info = _Characteristic(
      0x1001,
      const CharacteristicProperties(read: true),
      events,
      raw: [
        2,
        2,
        220,
        0,
        ...ServoPayload.u64(BigInt.one),
        ...ServoPayload.u32(0x7f),
        ...ServoPayload.u32(450000),
      ],
    );
    command = _Characteristic(
      0x1002,
      const CharacteristicProperties(write: true),
      events,
    );
    result = _Characteristic(
      0x1003,
      const CharacteristicProperties(indicate: true),
      events,
    );
    status =
        _Characteristic(
            0x1004,
            CharacteristicProperties(
              read: true,
              notify: notifySupported,
              indicate: indicateSupported,
            ),
            events,
            raw: _status92(),
          )
          ..notifying = notifySupported || indicateSupported
          ..simulateReadNotifyCollision = true;
    telemetry = _Characteristic(
      0x1005,
      CharacteristicProperties(notify: telemetryNotify),
      events,
    );
    transport = BluetoothServoTransport(
      _Device(
        _Service([
          info,
          command,
          result,
          status,
          if (telemetrySupported) telemetry,
        ]),
        testMtu: mtu,
      ),
    );
  }

  final events = <String>[];
  late final _Characteristic info, command, result, status, telemetry;
  late final BluetoothServoTransport transport;

  Future<void> close() async {
    await transport.close();
    await info.received.close();
    await command.received.close();
    await result.received.close();
    await status.received.close();
    await telemetry.received.close();
  }
}

void main() {
  test('1005 Notify stays independent from read-only STATUS polling', () async {
    final fixture = _Fixture(telemetrySupported: true);
    final controller = AcServoController();
    addTearDown(() async {
      controller.dispose();
      await fixture.close();
    });
    await controller.connectTransport(fixture.transport);
    expect(fixture.transport.telemetryAvailable, isTrue);
    expect(fixture.transport.telemetryMtu, 185);
    expect(controller.telemetrySubscribed, isTrue);
    expect(fixture.telemetry.notifying, isTrue);
    expect(fixture.status.notifying, isFalse);
    final event = fixture.transport.telemetry.first;
    fixture.telemetry.received.add([1, 2, 3]);
    expect(await event, [1, 2, 3]);
    await controller.refreshStatus();
    expect(fixture.telemetry.notifying, isTrue);
    expect(fixture.events, isNot(contains('read:$servoTelemetryUuid')));
    expect(fixture.events, isNot(contains('notify:$servoStatusUuid:true')));
    expect(fixture.command.written, isNull);
  });

  for (final condition in [(184, true), (185, false)]) {
    test(
      '1005 rejects missing Notify or insufficient MTU: $condition',
      () async {
        final fixture = _Fixture(
          telemetrySupported: true,
          mtu: condition.$1,
          telemetryNotify: condition.$2,
        );
        addTearDown(fixture.close);
        await fixture.transport.open();
        await expectLater(
          fixture.transport.subscribeTelemetry(true),
          throwsStateError,
        );
        expect(fixture.telemetry.notifying, isFalse);
      },
    );
  }

  test(
    'active STATUS notify reproduces a fragment returned as a read response',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      await fixture.transport.open();
      final racedRead = await fixture.transport.readStatus();
      expect(racedRead.length, 104);
      expect(
        () => ServoStatus.parse(racedRead, expectedBoot: BigInt.one),
        throwsFormatException,
      );
      await fixture.transport.prepareStatusReads();
      final raw = await fixture.transport.readStatus();
      expect(raw.length, 92);
      expect(ServoStatus.parse(raw, expectedBoot: BigInt.one).state, 2);
    },
  );

  for (final indicate in [false, true]) {
    test(
      'controller disables STATUS ${indicate ? 'indicate' : 'notify'} before its first read',
      () async {
        final fixture = _Fixture(
          notifySupported: !indicate,
          indicateSupported: indicate,
        );
        final controller = AcServoController();
        addTearDown(() async {
          controller.dispose();
          await fixture.close();
        });
        await controller.connectTransport(fixture.transport);
        expect(controller.connected, isTrue);
        expect(controller.status?.state, 2);
        expect(
          fixture.events.indexOf('notify:$servoStatusUuid:false'),
          lessThan(fixture.events.indexOf('read:$servoStatusUuid')),
        );
        expect(fixture.events, isNot(contains('notify:$servoStatusUuid:true')));
        expect(fixture.result.notifying, isTrue);
        expect(fixture.status.notifying, isFalse);
        await controller.disconnect();
      },
    );
  }

  test(
    'RESULT indications still deliver packets while STATUS notifications are disabled',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      await fixture.transport.open();
      await fixture.transport.subscribeResults();
      await fixture.transport.prepareStatusReads();
      final nextResult = fixture.transport.results.first;
      fixture.result.received.add([0x42, 0x54, 1, 3]);
      expect(await nextResult, [0x42, 0x54, 1, 3]);
      expect(fixture.result.notifying, isTrue);
      expect(fixture.status.notifying, isFalse);
    },
  );

  test('read-only STATUS needs no CCCD write and remains usable', () async {
    final fixture = _Fixture(notifySupported: false);
    addTearDown(fixture.close);
    await fixture.transport.open();
    await fixture.transport.prepareStatusReads();
    expect(fixture.events, isNot(contains('notify:$servoStatusUuid:false')));
    expect((await fixture.transport.readStatus()).length, 92);
  });

  test('command fragments retain write-with-response semantics', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    await fixture.transport.open();
    const packet = [0x42, 0x54, 1, 3, 1, 0, 0, 0, 0, 0, 1, 0, 2];
    await fixture.transport.writeCommand(packet);
    expect(fixture.command.written, packet);
    expect(fixture.command.withoutResponse, isFalse);
  });
}
