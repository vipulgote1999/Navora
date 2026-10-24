import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/core/utils/join_code.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/models/member.dart';
import 'package:navora/shared/models/trip.dart';

/// Typed join failures surfaced by [JoinTripScreen].
enum JoinTripFailure { invalidCode, notFound, full, generic }

/// Join-trip flow (TRIP-003 / TRIP-016): validate a `TRIP-XXXX` code, show a
/// host/destination/capacity preview, then join through
/// [tripRepositoryProvider.joinTrip] and pop with the joined trip id.
///
/// No navigation state is touched here (single navigation-exit choke point);
/// the caller only selects the returned trip.
class JoinTripScreen extends ConsumerStatefulWidget {
  /// Optional code prefilled by a deep link (`navora://join/<CODE>`). When
  /// set, the screen auto-runs the lookup so the preview appears immediately.
  final String? initialCode;

  const JoinTripScreen({super.key, this.initialCode});

  @override
  ConsumerState<JoinTripScreen> createState() => _JoinTripScreenState();
}

class _JoinTripScreenState extends ConsumerState<JoinTripScreen> {
  final _codeController = TextEditingController();
  Trip? _preview;
  String _lookupCode = '';
  JoinTripFailure? _failure;
  bool _looking = false;
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCode?.trim().toUpperCase();
    if (initial != null && initial.isNotEmpty) {
      _codeController.text = initial;
      // Cold-start links arrive before the first frame: look up post-frame so
      // the preview loads without freezing the launch.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _find();
      });
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  /// Normalises the typed code (trim + uppercase) before any lookup.
  String get _normalisedCode => _codeController.text.trim().toUpperCase();

  Future<void> _find() async {
    if (_looking || _joining) return;
    final code = _normalisedCode;
    if (!joinCodePattern.hasMatch(code)) {
      setState(() {
        _preview = null;
        _lookupCode = code;
        _failure = JoinTripFailure.invalidCode;
      });
      return;
    }
    setState(() {
      _looking = true;
      _preview = null;
      _failure = null;
      _lookupCode = code;
    });
    try {
      final trip = await ref.read(tripRepositoryProvider).findTripByCode(code);
      if (!mounted) return;
      setState(() {
        _looking = false;
        _preview = trip;
        _failure = trip == null ? JoinTripFailure.notFound : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _looking = false;
        _failure = JoinTripFailure.generic;
      });
    }
  }

  Future<void> _join() async {
    final trip = _preview;
    if (trip == null || _joining) return;
    setState(() {
      _joining = true;
      _failure = null;
    });
    try {
      final joined = await ref.read(tripRepositoryProvider).joinTrip(
            trip.joinCode,
            uid: ref.read(currentTripUidProvider),
          );
      if (!mounted) return;
      Navigator.of(context).pop(joined.id);
    } catch (error) {
      if (!mounted) return;
      final full = error is StateError &&
          error.message.toLowerCase().contains('full');
      setState(() {
        _joining = false;
        _failure = full ? JoinTripFailure.full : JoinTripFailure.generic;
      });
    }
  }

  String _failureMessage(JoinTripFailure failure) {
    switch (failure) {
      case JoinTripFailure.invalidCode:
        return 'Invalid code — use the format TRIP-XXXX.';
      case JoinTripFailure.notFound:
        return 'No trip found for $_lookupCode.';
      case JoinTripFailure.full:
        return 'Trip is full — no seats left.';
      case JoinTripFailure.generic:
        return "Couldn't join this trip. Try again.";
    }
  }

  /// Host label: the host member's name when known, else the host uid.
  String _hostLabel(List<Member> members, Trip trip) {
    for (final member in members) {
      if (member.role == MemberRole.host) {
        return member.displayName.isEmpty ? member.uid : member.displayName;
      }
    }
    return trip.hostUid;
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final members = preview == null
        ? const <Member>[]
        : ref.watch(tripMembersProvider(preview.id));
    final uid = ref.watch(currentTripUidProvider);
    final alreadyMember = preview != null &&
        members.any((member) => member.uid == uid);
    final full = preview != null &&
        !alreadyMember &&
        members.length >= preview.maxParticipants;
    final failure = _failure ?? (full ? JoinTripFailure.full : null);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Join trip')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Ask the host for their join code.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('join-trip-code'),
            controller: _codeController,
            autofocus: true,
            // Join codes are letters + digits (TRIP-XXXX): no numeric
            // keyboard (it would hide the letters); auto-capitalise instead.
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              labelText: 'Join code',
              hintText: 'TRIP-7K2Q',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_preview != null || _failure != null) {
                setState(() {
                  _preview = null;
                  _failure = null;
                });
              }
            },
            onSubmitted: (_) => _find(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('join-trip-find'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
            onPressed: _looking ? null : _find,
            child: _looking
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Find trip'),
          ),
          if (failure != null) ...[
            const SizedBox(height: 12),
            Text(
              _failureMessage(failure),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          if (preview != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Join preview',
                        style: theme.textTheme.labelLarge),
                    const SizedBox(height: 4),
                    Text(preview.name, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text('Host: ${_hostLabel(members, preview)}'),
                    Text('Destination: ${preview.destination}'),
                    Text(
                      '${members.length} of ${preview.maxParticipants} '
                      'riders',
                    ),
                    if (alreadyMember) ...[
                      const SizedBox(height: 8),
                      const Text('You are already in this trip.'),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const Key('join-trip-join'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 52),
                        ),
                        onPressed: full || _joining ? null : _join,
                        child: _joining
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(
                                alreadyMember ? 'Open trip' : 'Join trip',
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
