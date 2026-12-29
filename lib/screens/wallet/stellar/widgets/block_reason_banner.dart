import 'package:flutter/material.dart';
import '../../../../constants/app_colors.dart';
import '../../widgets/receive/receive_warning_banner.dart';

class BlockReasonBanner extends StatelessWidget {
  final String message;
  const BlockReasonBanner(this.message, {super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: ReceiveWarningBanner(
      message: message,
      iconColor: AppColors.warning,
      borderColor: AppColors.warning,
    ),
  );
}
