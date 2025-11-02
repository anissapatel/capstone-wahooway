import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'widgets/taskbar.dart';
import 'map.dart';
import 'profile_page.dart';
import 'firebase_auth_service.dart';
import 'map_picker.dart';

class AlertsPage extends StatefulWidget {
  const AlertsPage({super.key});

  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _locationController = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  bool _isSubmitting = false;
  double? _pickedLat;
  double? _pickedLon;

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _selectedDate = picked);
  }

  Future<void> _submitAlert() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();
    final location = _locationController.text.trim();
    final uid = FirebaseAuthService.currentUser?.uid;
    final email = FirebaseAuthService.currentUser?.email;

    // If the user is not signed in but your Firestore rules require auth,
    // bail early with a helpful message instead of attempting the write.
    if (uid == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You must be signed in to submit an alert.')));
        setState(() => _isSubmitting = false);
      }
      debugPrint('Attempted to submit alert while not signed in');
      return;
    }

    try {
      final doc = {
        'title': title,
        'description': desc,
        'specificLocation': location,
        'reportedDate': Timestamp.fromDate(_selectedDate),
        'createdAt': FieldValue.serverTimestamp(),
        'reporterUid': uid,
        'reporterEmail': email,
      };
      // include coords if available
      if (_pickedLat != null && _pickedLon != null) {
        doc['locationCoords'] = GeoPoint(_pickedLat!, _pickedLon!);
      }
      // Add a debug print so we can see progress in logs.
      // Wrap the add call with a timeout so the UI doesn't spin forever
      // if the Firestore SDK hangs for any reason.
      debugPrint('Submitting alert to Firestore: ${doc['title']}');
      final ref = await FirebaseFirestore.instance
          .collection('alerts')
          .add(doc)
          .timeout(const Duration(seconds: 15));
      debugPrint('Firestore add returned: ${ref.id}');
      if (!mounted) return;
      // Show a bottom MaterialBanner saying the report was sent, then auto-hide it.
      final messenger = ScaffoldMessenger.of(context);
      messenger.showMaterialBanner(
        MaterialBanner(
          content: const Text('Report sent'),
          actions: [
            TextButton(
              onPressed: () => messenger.hideCurrentMaterialBanner(),
              child: const Text('DISMISS'),
            ),
          ],
        ),
      );
      // also auto-hide after 3 seconds
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) ScaffoldMessenger.of(context).hideCurrentMaterialBanner();
      });
      _formKey.currentState!.reset();
      setState(() {
        _selectedDate = DateTime.now();
        _pickedLat = null;
        _pickedLon = null;
      });
    } catch (e) {
      // Distinguish timeout errors for clearer user feedback
      final errMsg = e is TimeoutException
          ? 'Submission timed out: Firestore did not respond within 15 seconds.'
          : 'Submission failed: $e';
      debugPrint(errMsg);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errMsg)));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Alerts')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(labelText: 'Report Title'),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter a title' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _descController,
                decoration: const InputDecoration(labelText: 'Report Description'),
                maxLines: 4,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter a description' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _locationController,
                decoration: InputDecoration(
                  labelText: 'Specific Location (optional)',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.map),
                    tooltip: 'Pick on map',
                    onPressed: () async {
                      // open map picker
                      final res = await Navigator.of(context).push<Map<String, double>>(MaterialPageRoute(builder: (_) => const MapPickerPage()));
                      if (res != null) {
                        final lat = res['lat']!;
                        final lon = res['lon']!;
                        _pickedLat = lat;
                        _pickedLon = lon;
                        _locationController.text = '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';
                        setState(() {});
                      }
                    },
                  ),
                ),
                // Location is optional for testing; allow empty values
                validator: (v) => null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Text('Date: ${_selectedDate.toLocal().toString().split(' ').first}')),
                  TextButton(onPressed: _pickDate, child: const Text('Select Date')),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _submitAlert,
                  child: _isSubmitting ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Submit Alert'),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: Taskbar(currentIndex: 2, onTap: (idx) async {
        // Order [Profile, Map, Alerts] => Alerts index 2
        if (idx == 2) return; // already on alerts
        if (idx == 0) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const ProfilePage()));
        } else if (idx == 1) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const MapScreen()));
        }
      }),
    );
  }
}
