import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/config/indiebase_config.dart';

void main() {
  test('selects the purchase channel for the native distribution', () {
    expect(proPaymentChannel(TargetPlatform.windows), ProPaymentChannel.paddle);
    expect(proPaymentChannel(TargetPlatform.android), ProPaymentChannel.paddle);
    expect(proPaymentChannel(TargetPlatform.iOS), ProPaymentChannel.apple);
    expect(
      proPaymentChannel(TargetPlatform.macOS, macOSDistribution: 'website'),
      ProPaymentChannel.paddle,
    );
    expect(
      proPaymentChannel(TargetPlatform.macOS, macOSDistribution: 'app-store'),
      ProPaymentChannel.apple,
    );
    expect(
      proPaymentChannel(TargetPlatform.macOS, macOSDistribution: ''),
      isNull,
    );
    expect(
      proPaymentChannel(TargetPlatform.macOS, macOSDistribution: 'invalid'),
      isNull,
    );
    expect(
      proPaymentChannel(
        TargetPlatform.macOS,
        macOSDistribution: 'app-store',
        isWeb: true,
      ),
      isNull,
    );
    expect(proPaymentChannel(TargetPlatform.windows, isWeb: true), isNull);
  });
}
