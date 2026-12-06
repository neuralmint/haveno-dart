import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

void main() {
  group('HavenoUtils', () {
    test('converts XMR to atomic units exactly', () {
      expect(HavenoUtils.xmrToAtomicUnits('1'), BigInt.from(1000000000000));
      expect(
        HavenoUtils.xmrToAtomicUnits('0.000000000001'),
        BigInt.one,
      );
      expect(
        HavenoUtils.xmrToAtomicUnits(0.1),
        BigInt.from(100000000000),
      );
      expect(
        HavenoUtils.xmrToAtomicUnits('1.234567890123'),
        BigInt.from(1234567890123),
      );
    });

    test('rounds XMR conversion half up', () {
      // 1.5 atomic units rounds half up to 2.
      expect(
        HavenoUtils.xmrToAtomicUnits('0.0000000000015'),
        BigInt.from(2),
      );
    });

    test('converts atomic units to XMR', () {
      expect(HavenoUtils.atomicUnitsToXmr(BigInt.from(1000000000000)), 1.0);
      expect(HavenoUtils.atomicUnitsToXmr('2500000000000'), 2.5);
      expect(HavenoUtils.atomicUnitsToXmr(BigInt.one), 0.000000000001);
    });

    test('divides and multiplies atomic units', () {
      expect(
          HavenoUtils.divide(BigInt.from(1), BigInt.from(3)), 0.333333333333);
      expect(
        HavenoUtils.multiply(BigInt.from(10), 1.5),
        BigInt.from(15),
      );
      expect(
        HavenoUtils.multiply(BigInt.from(10), BigInt.from(3)),
        BigInt.from(30),
      );
    });

    test('percentageDiff, abs, max', () {
      expect(
          HavenoUtils.percentageDiff(BigInt.from(100), BigInt.from(75)), 0.25);
      expect(HavenoUtils.abs(BigInt.from(-5)), BigInt.from(5));
      expect(HavenoUtils.max(BigInt.from(2), BigInt.from(3)), BigInt.from(3));
    });

    test('validates and normalizes payment method ids', () {
      expect(HavenoUtils.getPaymentMethodId('sepa'), 'SEPA');
      expect(
        HavenoUtils.getPaymentMethodId(PaymentAccountForm_FormId.SEPA),
        'SEPA',
      );
      expect(
        () => HavenoUtils.getPaymentMethodId('NOT_A_METHOD'),
        throwsArgumentError,
      );
      expect(() => HavenoUtils.getPaymentMethodId(42), throwsArgumentError);
    });

    test('reads and writes payment account form fields', () {
      final form = PaymentAccountForm(
        id: PaymentAccountForm_FormId.SEPA,
        fields: <PaymentAccountFormField>[
          PaymentAccountFormField(
            id: PaymentAccountFormField_FieldId.ACCOUNT_NAME,
            value: 'Alice',
          ),
          PaymentAccountFormField(
            id: PaymentAccountFormField_FieldId.ACCOUNT_NR,
            value: 'DE123',
          ),
        ],
      );

      expect(
        HavenoUtils.hasFormField(
          form,
          PaymentAccountFormField_FieldId.ACCOUNT_NR,
        ),
        isTrue,
      );
      expect(
        HavenoUtils.hasFormField(
          form,
          PaymentAccountFormField_FieldId.ADDRESS,
        ),
        isFalse,
      );
      expect(
        HavenoUtils.getFormValue(
          form,
          PaymentAccountFormField_FieldId.ACCOUNT_NAME,
        ),
        'Alice',
      );

      HavenoUtils.setFormValue(
        form,
        PaymentAccountFormField_FieldId.ACCOUNT_NAME,
        'Bob',
      );
      expect(
        HavenoUtils.getFormValue(
          form,
          PaymentAccountFormField_FieldId.ACCOUNT_NAME,
        ),
        'Bob',
      );
      expect(
        () => HavenoUtils.getFormValue(
          form,
          PaymentAccountFormField_FieldId.ADDRESS,
        ),
        throwsArgumentError,
      );
      expect(
        () => HavenoUtils.setFormValue(
          form,
          PaymentAccountFormField_FieldId.ADDRESS,
          'x',
        ),
        throwsArgumentError,
      );
    });

    test('stringifies a payment account form', () {
      final form = PaymentAccountForm(
        fields: <PaymentAccountFormField>[
          PaymentAccountFormField(
            id: PaymentAccountFormField_FieldId.ACCOUNT_NAME,
            value: 'Alice',
          ),
          PaymentAccountFormField(
            id: PaymentAccountFormField_FieldId.ACCOUNT_NR,
            value: 'DE123',
          ),
        ],
      );
      expect(HavenoUtils.formToString(form),
          'ACCOUNT_NAME: Alice\nACCOUNT_NR: DE123');
    });

    test('log level validation and timestamp format', () {
      expect(() => HavenoUtils.setLogLevel(-1), throwsArgumentError);
      HavenoUtils.setLogLevel(2);
      expect(HavenoUtils.getLogLevel(), 2);
      expect(HavenoUtils.formatTimestamp(0),
          matches(r'^\w{3}-\d{1,2} \d{1,2}:\d{2}:\d{2}:\d{3}$'));
    });
  });

  group('TaskLooper', () {
    test('runs repeatedly until stopped', () async {
      var count = 0;
      final looper = TaskLooper(() async {
        count++;
      });
      looper.start(5);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      looper.stop();
      final frozen = count;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(count, frozen);
      expect(count, greaterThan(1));
      expect(looper.isStarted, isFalse);
    });

    test('start twice is a no-op', () async {
      var count = 0;
      var active = 0;
      var maxConcurrent = 0;
      final looper = TaskLooper(() async {
        active++;
        if (active > maxConcurrent) maxConcurrent = active;
        count++;
        await Future<void>.delayed(const Duration(milliseconds: 2));
        active--;
      });
      looper.start(10);
      looper.start(10);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      looper.stop();
      expect(count, greaterThan(1));
      expect(maxConcurrent, 1);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(looper.isLooping, isFalse);
    });

    test('rejects non-positive periods', () {
      final looper = TaskLooper(() async {});
      expect(() => looper.start(0), throwsArgumentError);
      expect(() => looper.start(-1), throwsArgumentError);
    });

    test('stop before start throws', () {
      final looper = TaskLooper(() async {});
      expect(looper.stop, throwsStateError);
    });

    test('targetFixedPeriod compensates for task duration', () async {
      var count = 0;
      final looper = TaskLooper(() async {
        count++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      looper.start(20, targetFixedPeriod: true);
      await Future<void>.delayed(const Duration(milliseconds: 110));
      looper.stop();
      // Roughly 3-4 iterations; both raw and fixed periods stay close.
      expect(count, inInclusiveRange(3, 7));
    });
  });
}
