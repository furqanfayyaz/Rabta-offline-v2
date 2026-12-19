import 'package:flutter/material.dart';

const Color kBg = Color(0xFF07100C);
const Color kPanel = Color(0xFF0E1C15);
const Color kEmerald = Color(0xFF00FF9C);
const Color kEmeraldDim = Color(0xFF1C6B4A);
const Color kAmber = Color(0xFFFFC857);
const Color kDanger = Color(0xFFFF3B4E);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: kEmerald,
    brightness: Brightness.dark,
  ).copyWith(
    primary: kEmerald,
    onPrimary: Colors.black,
    surface: kBg,
    error: kDanger,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: kBg,
    appBarTheme: const AppBarThemeData(backgroundColor: kBg),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: kPanel,
      indicatorColor: kEmeraldDim,
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      filled: true,
      fillColor: kPanel,
      border: OutlineInputBorder(),
    ),
  );
}
