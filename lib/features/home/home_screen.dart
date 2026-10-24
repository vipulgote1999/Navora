import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/map_shell.dart';

/// P0 home: maps-first shell. Keeps the class name for route compat;
/// the convoy map owns the Create/Join flows.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const MapShell();
  }
}
