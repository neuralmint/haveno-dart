import 'dart:async';
import 'dart:io';

import 'package:decimal/decimal.dart';

import 'protobuf/pb.pb.dart';

/// Collection of utilities for working with Haveno.
///
/// Port of `HavenoUtils` from haveno-ts.
class HavenoUtils {
  HavenoUtils._();

  /// Current log level. A message is logged when its level is greater than or
  /// equal to this value.
  static int logLevel = 0;

  static const List<String> months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static int lastLogTimeMs = 0;

  /// Atomic units per XMR (12 decimal places).
  static final BigInt auPerXmr = BigInt.from(1000000000000);

  /// Set the log level with 0 being least verbose.
  static void setLogLevel(int level) {
    if (level < 0) {
      throw ArgumentError.value(level, 'level', 'Log level must be >= 0');
    }
    logLevel = level;
  }

  /// Get the log level.
  static int getLogLevel() => logLevel;

  /// Log a message at the given level.
  static void log(int level, String msg) {
    if (level < 0) {
      throw ArgumentError.value(level, 'level', 'Log level must be >= 0');
    }
    if (logLevel >= level) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final sinceLast =
          lastLogTimeMs == 0 ? '\t' : ' (+${now - lastLogTimeMs} ms)';
      lastLogTimeMs = now;
      // ignore: avoid_print
      print('${formatTimestamp(now)}$sinceLast\t[L$level] $msg');
    }
  }

  /// Format a timestamp as e.g. `Jul-07 13:04:09:123`.
  static String formatTimestamp(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    return '${months[date.month - 1]}-${date.day} ${date.hour}:'
        '${date.minute.toString().padLeft(2, '0')}:'
        '${date.second.toString().padLeft(2, '0')}:'
        '${date.millisecond.toString().padLeft(3, '0')}';
  }

  /// Wait for the given duration.
  static Future<void> waitFor(int durationMs) =>
      Future<void>.delayed(Duration(milliseconds: durationMs));

  /// Kill the given process and complete once it exited.
  ///
  /// [signal] defaults to `ProcessSignal.sigint` on POSIX platforms.
  static Future<void> kill(Process process, {ProcessSignal? signal}) async {
    process.kill(signal ?? ProcessSignal.sigint);
    await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }

  /// Convert XMR to atomic units, rounding half up.
  static BigInt xmrToAtomicUnits(Object amountXmr) {
    final amount = Decimal.parse(amountXmr.toString());
    return (amount * Decimal.fromBigInt(auPerXmr)).round().toBigInt();
  }

  /// Convert atomic units to XMR, rounded half up to 12 decimal places.
  static double atomicUnitsToXmr(Object amountAtomicUnits) {
    final amount = Decimal.parse(amountAtomicUnits.toString());
    return _divideToTwelve(amount, Decimal.fromBigInt(auPerXmr));
  }

  /// Divide one atomic unit amount by another, rounded to 12 decimals.
  static double divide(BigInt au1, BigInt au2) {
    return _divideToTwelve(
      Decimal.fromBigInt(au1),
      Decimal.fromBigInt(au2),
    );
  }

  static double _divideToTwelve(Decimal dividend, Decimal divisor) {
    final decimal = (dividend / divisor).toDecimal(
      scaleOnInfinitePrecision: 12,
      toBigInt: (value) => value.round(),
    );
    return decimal.round(scale: 12).toDouble();
  }

  /// Multiply a [BigInt] by a number or [BigInt], rounding half up.
  static BigInt multiply(BigInt a, Object b) {
    return (Decimal.fromBigInt(a) * Decimal.parse(b.toString()))
        .round()
        .toBigInt();
  }

  /// Calculate the percentage difference from [a] to [b].
  static double percentageDiff(BigInt a, BigInt b) => divide(a - b, a);

  /// Return the absolute value of [a].
  static BigInt abs(BigInt a) => a < BigInt.zero ? -a : a;

  /// Return the maximum of two values.
  static BigInt max(BigInt bi1, BigInt bi2) => bi1 > bi2 ? bi1 : bi2;

  // ------------------------- PAYMENT ACCOUNT FORMS --------------------------

  /// Validate and normalize a payment method id.
  ///
  /// Accepts a [String] such as `SEPA` or a [PaymentAccountForm_FormId] and
  /// returns the canonical string id.
  static String getPaymentMethodId(Object id) {
    if (id is String) {
      final normalized = id.toUpperCase();
      final exists = PaymentAccountForm_FormId.values
          .any((value) => value.name == normalized);
      if (!exists) throw ArgumentError('Invalid payment method: $normalized');
      return normalized;
    }
    if (id is PaymentAccountForm_FormId) return id.name;
    throw ArgumentError.value(id, 'id', 'Unsupported payment method id');
  }

  /// Stringify a payment account form as `FIELD: value` lines.
  static String formToString(PaymentAccountForm form) {
    final buffer = StringBuffer();
    for (final field in form.fields) {
      buffer.writeln('${field.id.name}: ${getFormValue(form, field.id)}');
    }
    return buffer.toString().trim();
  }

  /// Whether the form has a field with [fieldId].
  static bool hasFormField(
    PaymentAccountForm form,
    PaymentAccountFormField_FieldId fieldId,
  ) =>
      form.fields.any((field) => field.id == fieldId);

  /// Get the value of [fieldId] from [form].
  static String getFormValue(
    PaymentAccountForm form,
    PaymentAccountFormField_FieldId fieldId,
  ) {
    for (final field in form.fields) {
      if (field.id == fieldId) return field.value;
    }
    throw ArgumentError(
        'PaymentAccountForm does not have field ${fieldId.name}');
  }

  /// Set the value of [fieldId] in [form].
  static void setFormValue(
    PaymentAccountForm form,
    PaymentAccountFormField_FieldId fieldId,
    String value,
  ) {
    for (final field in form.fields) {
      if (field.id == fieldId) {
        field.value = value;
        return;
      }
    }
    throw ArgumentError(
        'PaymentAccountForm does not have field ${fieldId.name}');
  }
}
