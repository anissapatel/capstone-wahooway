import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'widgets/taskbar.dart';
import 'widgets/wahoo_logo.dart';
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

    final uid = FirebaseAuthService.currentUser?.uid;
    final email = FirebaseAuthService.currentUser?.email;

    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be signed in to submit an alert.')),
      );
      return;
    }
    if (_pickedLat == null || _pickedLon == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please pick a location.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final doc = {
        'title': _titleController.text.trim(),
        'description': _descController.text.trim(),
        'specificLocation': _locationController.text.trim(),
        'reportedDate': Timestamp.fromDate(_selectedDate),
        'createdAt': FieldValue.serverTimestamp(),
        'reporterUid': uid,
        'reporterEmail': email,
        'locationCoords': GeoPoint(_pickedLat!, _pickedLon!),
        'resolvedBy': <String>[],
        'hiddenFor': <String, bool>{},
        'resolvedCount': 0,
        'isClosed': false,
      };

      await FirebaseFirestore.instance
          .collection('alerts')
          .add(doc)
          .timeout(const Duration(seconds: 10));

      // Go to the map and focus the camera on this new alert
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => MapScreen(
            focusLat: _pickedLat!,
            focusLon: _pickedLon!,
            focusZoom: 18.0,
            focusToast: 'Alert pinned here',
          ),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Alerts'),

      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 20),
                child: WahooLogo(height: 60),
              ),
              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(labelText: 'Report Title'),
                validator: (v) => v!.isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _descController,
                decoration: const InputDecoration(labelText: 'Report Description'),
                maxLines: 4,
                validator: (v) => v!.isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _locationController,
                readOnly: true,
                decoration: InputDecoration(
                  labelText: 'Pick Location on Map',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.location_on),
                    onPressed: () async {
                      final result = await Navigator.of(context).push<Map<String, double>>(
                        MaterialPageRoute(builder: (_) => const MapPickerPage()),
                      );
                      if (result != null) {
                        _pickedLat = result['lat'];
                        _pickedLon = result['lon'];
                        _locationController.text =
                            "${_pickedLat!.toStringAsFixed(6)}, ${_pickedLon!.toStringAsFixed(6)}";
                        setState(() {});
                      }
                    },
                  ),
                ),
                validator: (_) => (_pickedLat == null || _pickedLon == null)
                    ? 'Please pick a location'
                    : null,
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
                  child: _isSubmitting
                      ? const CircularProgressIndicator(strokeWidth: 2)
                      : const Text('Submit Alert'),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: Taskbar(
        currentIndex: 2,
        onTap: (idx) {
          if (idx == 0) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const ProfilePage()),
            );
          } else if (idx == 1) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const MapScreen()),
            );
          }
        },
      ),
    );
  }
}
