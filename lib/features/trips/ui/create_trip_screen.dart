import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';

/// Capacity choices. P0 spec caps a trip at 5 riders (host included).
const List<int> createTripCapacityOptions = [2, 3, 4, 5];

/// Create-trip form (TRIP-002).
///
/// Writes only through [tripRepositoryProvider.createTrip] so the Firestore
/// swap stays a one-file change, then pops with the new trip id for the
/// caller to select. Repository failures never escape: they surface as an
/// inline message with a retry button.
class CreateTripScreen extends ConsumerStatefulWidget {
  const CreateTripScreen({super.key});

  @override
  ConsumerState<CreateTripScreen> createState() => _CreateTripScreenState();
}

class _CreateTripScreenState extends ConsumerState<CreateTripScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _destinationController = TextEditingController();
  int _capacity = 5;
  bool _submitting = false;
  bool _failed = false;

  @override
  void dispose() {
    _nameController.dispose();
    _destinationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _failed = false;
    });
    try {
      final trip = await ref.read(tripRepositoryProvider).createTrip(
            name: _nameController.text.trim(),
            // No start-point picker yet: the trip starts where the user is.
            // Honest label, no fabricated coordinates.
            origin: 'Your location',
            destination: _destinationController.text.trim(),
            hostUid: ref.read(currentTripUidProvider),
            maxParticipants: _capacity,
          );
      if (!mounted) return;
      Navigator.of(context).pop(trip.id);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create trip')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              key: const Key('create-trip-name'),
              controller: _nameController,
              textInputAction: TextInputAction.next,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Trip name',
                hintText: 'Weekend ride to Lonavala',
                border: OutlineInputBorder(),
              ),
              validator: (value) =>
                  (value == null || value.trim().isEmpty)
                      ? 'Enter a trip name'
                      : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('create-trip-destination'),
              controller: _destinationController,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Destination',
                hintText: 'Lonavala',
                border: OutlineInputBorder(),
              ),
              validator: (value) =>
                  (value == null || value.trim().isEmpty)
                      ? 'Enter a destination'
                      : null,
              onFieldSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              key: const Key('create-trip-capacity'),
              initialValue: _capacity,
              decoration: const InputDecoration(
                labelText: 'Capacity (riders)',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final capacity in createTripCapacityOptions)
                  DropdownMenuItem<int>(
                    value: capacity,
                    child: Text('$capacity riders'),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _capacity = value);
              },
            ),
            const SizedBox(height: 8),
            Text(
              'You ride as the host. Share the join code once the trip is '
              'created.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_failed) ...[
              const SizedBox(height: 12),
              Text(
                "Couldn't create the trip. Try again.",
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: _submit,
                child: const Text('Try again'),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('create-trip-submit'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 52),
              ),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Create trip'),
            ),
          ],
        ),
      ),
    );
  }
}
