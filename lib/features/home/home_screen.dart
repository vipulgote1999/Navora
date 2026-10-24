import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/map_shell.dart';
import 'package:navora/features/trips/ui/create_trip_screen.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';

/// P0 home: maps-first shell. Keeps the class name for route compat;
/// the convoy map owns the Create/Join flows.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const MapShell();
  }
}

/// Back-compat route names still constructed by [MapShell]'s Contribute
/// overlay (map_shell.dart is owned by the W0-2 task, so it is not edited
/// here). Both now open the real create/join screens — the placeholder
/// bodies are gone. W0-2 should import [CreateTripScreen] and
/// [JoinTripScreen] directly and delete these aliases.
typedef CreateTripPlaceholderScreen = CreateTripScreen;
typedef JoinTripPlaceholderScreen = JoinTripScreen;
