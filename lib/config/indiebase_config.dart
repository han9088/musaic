import 'package:flutter/foundation.dart';

import 'env.dart';

enum ProPaymentChannel { apple, paddle }

ProPaymentChannel? proPaymentChannel(
  TargetPlatform platform, {
  bool isWeb = kIsWeb,
  String macOSDistribution = Env.macOSDistribution,
}) {
  if (isWeb) return null;
  return switch (platform) {
    TargetPlatform.iOS => ProPaymentChannel.apple,
    TargetPlatform.android ||
    TargetPlatform.windows => ProPaymentChannel.paddle,
    TargetPlatform.macOS => switch (macOSDistribution) {
      'app-store' => ProPaymentChannel.apple,
      'website' => ProPaymentChannel.paddle,
      _ => null,
    },
    _ => null,
  };
}
