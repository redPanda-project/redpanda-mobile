import 'package:flutter/material.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The heading of one part of a page.
class SectionTitle extends StatelessWidget {
  final String text;

  const SectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.of(context).accent,
        ),
      ),
    ),
  );
}
