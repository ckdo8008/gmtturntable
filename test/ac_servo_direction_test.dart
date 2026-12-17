import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_direction.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';

ServoStatus _status(
  int counts, {
  int boot = 1,
  int session = 9,
  int ratioN = 10,
  int ratioD = 1,
  int timeUs = 1000000,
  int age = 1000,
  int evidence = 0x10,
  int wkc = 3,
  int error = 0,
}) => ServoStatus(
  boot: BigInt.from(boot),
  token: BigInt.one,
  state: 7,
  owner: 1,
  evidence: evidence,
  session: BigInt.from(session),
  snapshotSeq: timeUs ~/ 20000,
  feedbackUs: BigInt.from(timeUs),
  ageUs: age,
  targetRaw: -6990507,
  velocityRaw: -6990507,
  positionRaw: counts & 0x7fffffff,
  unwrappedCounts: counts,
  ratioN: ratioN,
  ratioD: ratioD,
  controlword: 15,
  statusword: 0x627,
  driveError: error,
  wkcWire: wkc,
);

void main() {
  test(
    'app default maps negative BLE rotation to positive normal playback',
    () {
      expect(kAcServoCwMotorSign, -1);
      final model = ServoRelativePosition();
      final baseline = _status(100);
      final next = _status(100 - 8388608, timeUs: 1020000);
      model.ingestStatus(baseline);
      model.ingestStatus(next);
      expect(model.outputRelativeTurns(), -0.1);
      expect(model.outputRelativeTurns(cwMotorSign: kAcServoCwMotorSign), 0.1);
      expect(model.outputRelativeDegrees(cwMotorSign: kAcServoCwMotorSign), 36);
      expect(next.unwrappedCounts, 100 - 8388608);
      expect(next.velocityRaw, -6990507);
    },
  );

  test(
    'relative position subtracts same-session baseline before conversion',
    () {
      final model = ServoRelativePosition();
      expect(model.outputRelativeTurns(), isNull);
      const baseline = 0x4000000000000000;
      final first = _status(baseline);
      model.ingestStatus(first);
      expect(model.outputRelativeTurns(), 0);
      model.ingestStatus(_status(baseline + 12, timeUs: 1020000));
      expect(model.outputRelativeTurns(), closeTo(12 / 8388608 / 10, 1e-18));
      expect(
        model.outputRelativeTurns(cwMotorSign: -1),
        closeTo(-12 / 8388608 / 10, 1e-18),
      );
      expect(
        model.outputRelativeDegrees(cwMotorSign: -1),
        closeTo(-12 / 8388608 / 10 * 360, 1e-15),
      );
      expect(first.unwrappedCounts, baseline);
      expect(first.outputEstimatedTurns, baseline / 8388608 / 10);
      expect(
        () => model.outputRelativeTurns(cwMotorSign: 0),
        throwsArgumentError,
      );
    },
  );

  test('boot, session and ratio changes establish a new position baseline', () {
    final model = ServoRelativePosition();
    model.ingestStatus(_status(100));
    model.ingestStatus(_status(8388708, timeUs: 1020000));
    expect(model.outputRelativeTurns(), 0.1);
    model.ingestStatus(_status(400, session: 10, timeUs: 1040000));
    expect(model.outputRelativeTurns(), 0);
    model.ingestStatus(_status(800, boot: 2, session: 10));
    expect(model.outputRelativeTurns(), 0);
    model.ingestStatus(_status(1600, boot: 2, session: 10, ratioN: 20));
    expect(model.outputRelativeTurns(), 0);
    model.reset();
    expect(model.hasBaseline, isFalse);
    expect(model.outputRelativeTurns(), isNull);
  });

  test('invalid feedback never creates or overwrites a position baseline', () {
    final model = ServoRelativePosition();
    model.ingestStatus(_status(500, age: 0xffffffff));
    expect(model.hasBaseline, isFalse);
    model.ingestStatus(_status(600, evidence: 0));
    expect(model.hasBaseline, isFalse);
    model.ingestStatus(_status(700, wkc: 1));
    expect(model.hasBaseline, isFalse);
    model.ingestStatus(_status(100));
    model.ingestStatus(_status(999999, timeUs: 1020000, wkc: 1));
    expect(model.outputRelativeTurns(), isNull);
    model.ingestStatus(_status(8388708, timeUs: 1040000, error: 12));
    expect(model.outputRelativeTurns(), 0.1);
  });

  test(
    'old or conflicting STATUS snapshots cannot move the position readout',
    () {
      final model = ServoRelativePosition();
      model.ingestStatus(_status(100));
      model.ingestStatus(_status(8388708, timeUs: 1020000));
      expect(model.outputRelativeTurns(), 0.1);
      model.ingestStatus(_status(-999999, timeUs: 1010000));
      expect(model.outputRelativeTurns(), isNull);
      model.ingestStatus(_status(8388708, timeUs: 1020000));
      expect(model.outputRelativeTurns(), 0.1);
      model.ingestStatus(_status(999999, timeUs: 1020000));
      expect(model.outputRelativeTurns(), isNull);
      model.ingestStatus(_status(16777316, timeUs: 1040000));
      expect(model.outputRelativeTurns(), 0.2);
    },
  );
}
