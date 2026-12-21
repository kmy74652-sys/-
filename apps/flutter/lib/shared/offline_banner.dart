import 'package:flutter/material.dart';

/// Compact offline notice shown as a floating overlay above the app navigation.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: 6,
    shadowColor: const Color(0x33000000),
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsetsDirectional.only(start: 12, end: 6, top: 4, bottom: 4),
      child: Row(
        textDirection: TextDirection.rtl,
        children: [
          const Expanded(
            child: Text(
              'غير متصل',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: Color(0xFF1F2937),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF1D4ED8),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 40),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('إعادة المحاولة'),
          ),
        ],
      ),
    ),
  );
}
