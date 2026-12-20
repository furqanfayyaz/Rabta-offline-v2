import 'package:flutter/material.dart';

/// Shared transparent brand mark used in the app's own screens.
class RabtaLogo extends StatelessWidget {
  const RabtaLogo({super.key, this.size = 48, this.decorative = false});

  final double size;
  final bool decorative;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/branding/rabta_logo.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.medium,
    excludeFromSemantics: decorative,
    semanticLabel: decorative ? null : 'RabtaOffline logo',
  );
}
