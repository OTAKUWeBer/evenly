import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../main.dart';

const brand = Color(0xFF12B886); // fresh green: "all square"
const owedColor = Color(0xFF12B886);
const oweColor = Color(0xFFF0663F);

ThemeData buildTheme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: brand, brightness: b);
  final dark = b == Brightness.dark;
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: dark ? const Color(0xFF0F1513) : const Color(0xFFF5F8F6),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: dark ? const Color(0xFF18211E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1D2724) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      extendedTextStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
    ),
  );
}

/// Centres content and keeps it phone-width on big desktop windows.
class Narrow extends StatelessWidget {
  const Narrow({super.key, required this.child, this.maxWidth = 720});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}

/// Round avatar with a person's initial, coloured from their id.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.id, required this.name, this.size = 40, this.photo});
  final String id;
  final String name;
  final double size;

  /// Shown instead of the initial. If null, the member's saved contact photo
  /// (if any) is used.
  final Uint8List? photo;

  static const _palette = [
    Color(0xFF5C7CFA),
    Color(0xFFF76707),
    Color(0xFF12B886),
    Color(0xFFE64980),
    Color(0xFF7950F2),
    Color(0xFF1098AD),
    Color(0xFFFAB005),
    Color(0xFF40C057),
  ];

  @override
  Widget build(BuildContext context) {
    final color = _palette[id.codeUnits.fold<int>(0, (s, c) => s + c) % _palette.length];
    final img = photo ?? AppScope.maybeOf(context)?.photoOf(id);
    if (img != null) {
      return Semantics(
        label: name,
        child: CircleAvatar(
          radius: size / 2,
          backgroundColor: color.withValues(alpha: 0.18),
          backgroundImage: MemoryImage(img),
          onBackgroundImageError: (_, _) {}, // a broken image just shows the colour
        ),
      );
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: color.withValues(alpha: 0.18),
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: size * 0.42),
      ),
    );
  }
}
