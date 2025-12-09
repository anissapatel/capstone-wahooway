import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/firebase_auth_service.dart';
import '../map/alerts_controller.dart' as alerts_ctl;
import 'package:shared_preferences/shared_preferences.dart';
import 'map_screen.dart';
import 'profile_page.dart';
import '../widgets/taskbar.dart';
import '../map_picker.dart';

/// Alert reporting and management screen.
/// Allows users to create new accessibility alerts, view existing ones,
/// and manage alert visibility and resolution status.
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
  double _alertIconSize = 1.0;

  // ---- de-dupe tuning ----
  static const double _dupRadiusMeters = 5.0;       // distance threshold
  static const int _recencyDays = 30;               // only look back this far
  static const List<Set<String>> _keywordGroups = [
    {'ramp', 'curb ramp', 'curbramp'},
    {'elevator', 'lift'},
    {'stairs', 'stair', 'steps'},
    {'door', 'entrance', 'entry'},
    {'sidewalk', 'walkway', 'path'},
    {'crosswalk', 'crossing'},
  ];

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadAlertIconSize();
  }

  Future<void> _loadAlertIconSize() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getDouble('alerts_icon_size') ?? 1.0;
    if (!mounted) return;
    setState(() => _alertIconSize = v);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isBefore(today) ? today : _selectedDate,
      firstDate: today, // Only allow today and future dates
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _selectedDate = picked);
  }

  Future<void> _openLocationPicker() async {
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
  }


  // --- MAIN SUBMIT ---
  // Future<void> _submitAlert() async {
  //   if (!_formKey.currentState!.validate()) return;

  //   final uid = FirebaseAuthService.currentUser?.uid;
  //   final email = FirebaseAuthService.currentUser?.email;

  //   if (uid == null) {
  //     _toast('You must be signed in to submit an alert.');
  //     return;
  //   }
  //   if (_pickedLat == null || _pickedLon == null) {
  //     _toast('Please pick a location');
  //     return;
  //   }

  //   setState(() => _isSubmitting = true);

  //   try {
  //     // 1) de-dupe check
  //     final isDup = await _isDuplicateAlert(
  //       lat: _pickedLat!,
  //       lon: _pickedLon!,
  //       title: _titleController.text.trim(),
  //     );

  //     if (isDup) {
  //       _toast('This alert already exists nearby.');
  //       setState(() => _isSubmitting = false);
  //       return;
  //     }

  //     // 2) create document
  //     final doc = {
  //       'title': _titleController.text.trim(),
  //       'description': _descController.text.trim(),
  //       'specificLocation': _locationController.text.trim(),
  //       'reportedDate': Timestamp.fromDate(_selectedDate),
  //       'createdAt': FieldValue.serverTimestamp(),
  //       'reporterUid': uid,
  //       'reporterEmail': email,
  //       'locationCoords': GeoPoint(_pickedLat!, _pickedLon!),

  //       // (optional fields used elsewhere in your app)
  //       'resolveVotes': <String, bool>{},
  //       'isResolved': false,
  //     };

  //     await FirebaseFirestore.instance
  //         .collection('alerts')
  //         .add(doc)
  //         .timeout(const Duration(seconds: 10));

  //     _toast('Alert submitted');

  //     // reset form
  //     _formKey.currentState!.reset();
  //     _locationController.clear();
  //     _pickedLat = null;
  //     _pickedLon = null;
  //     setState(() => _selectedDate = DateTime.now());
  //   } catch (e) {
  //     _toast('Error: $e');
  //   } finally {
  //     setState(() => _isSubmitting = false);
  //   }
  // }
  Future<void> _submitAlert() async {
    if (!_formKey.currentState!.validate()) return;

    final uid = FirebaseAuthService.currentUser?.uid;
    final email = FirebaseAuthService.currentUser?.email;

    if (uid == null) {
      _toast('You must be signed in to submit an alert.');
      return;
    }
    if (_pickedLat == null || _pickedLon == null) {
      _toast('Please pick a location');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      // 1) de-dupe check
      final isDup = await _isDuplicateAlert(
        lat: _pickedLat!,
        lon: _pickedLon!,
        title: _titleController.text.trim(),
      );

      if (isDup) {
        _toast('This alert already exists nearby.');
        setState(() => _isSubmitting = false);
        return;
      }

      // 2) Build alert document
      final doc = {
        'title': _titleController.text.trim(),
        'description': _descController.text.trim(),
        'specificLocation': _locationController.text.trim(),
        'reportedDate': Timestamp.fromDate(_selectedDate),
        'createdAt': FieldValue.serverTimestamp(),
        'reporterUid': uid,
        'reporterEmail': email,
        'locationCoords': GeoPoint(_pickedLat!, _pickedLon!),
        'resolveVotes': <String, bool>{},
        'isResolved': false,
      };

      // 3) Upload to Firestore
      await FirebaseFirestore.instance
          .collection('alerts')
          .add(doc)
          .timeout(const Duration(seconds: 10));

      _toast('Alert submitted');

      // ---- RESET FORM ----
      _formKey.currentState!.reset();
      _titleController.clear();
      _descController.clear();
      _locationController.clear();
      _pickedLat = null;
      _pickedLon = null;

      setState(() {
        _selectedDate = DateTime.now();
      });

      // ---- REDIRECT TO MAP ----
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const MapScreen()),
        );
      }

    } catch (e) {
      _toast('Error: $e');
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }


  // --- DUPLICATE CHECK ---
  Future<bool> _isDuplicateAlert({
    required double lat,
    required double lon,
    required String title,
  }) async {
    final since = DateTime.now().subtract(Duration(days: _recencyDays));

    // fetch recent alerts only (keeps it light; adjust as you like)
    final snap = await FirebaseFirestore.instance
        .collection('alerts')
        .where('createdAt', isGreaterThan: Timestamp.fromDate(since))
        .get();

    final a = _normalize(title);

    for (final doc in snap.docs) {
      final data = doc.data();

      // skip resolved alerts if your app sets this flag
      if ((data['isResolved'] == true)) continue;

      final gp = data['locationCoords'];
      if (gp is! GeoPoint) continue;

      final dMeters = _haversineMeters(lat, lon, gp.latitude, gp.longitude);
      if (dMeters > _dupRadiusMeters) continue;

      final b = _normalize((data['title'] ?? '').toString());

      if (_titlesSimilar(a, b)) return true;
    }

    return false;
  }

  // simple, forgiving similarity: shared keyword group OR any shared 4+ letter word
  bool _titlesSimilar(String a, String b) {
    for (final group in _keywordGroups) {
      final inA = group.any((w) => a.contains(w));
      final inB = group.any((w) => b.contains(w));
      if (inA && inB) return true;
    }
    final wordsA = a.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 4).toSet();
    final wordsB = b.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 4).toSet();
    return wordsA.intersection(wordsB).isNotEmpty;
  }

  String _normalize(String s) => s.toLowerCase().trim();

  // Haversine distance in meters
  double _haversineMeters(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371000.0; // meters
    double toRad(double d) => d * math.pi / 180.0;

    final dLat = toRad(lat2 - lat1);
    final dLon = toRad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(toRad(lat1)) * math.cos(toRad(lat2)) *
            math.sin(dLon / 2) * math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return r * c;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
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
                onTap: _openLocationPicker,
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
                validator: (_) =>
                    (_pickedLat == null || _pickedLon == null) ? 'Please pick a location' : null,
              ),

              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text('Date: ${_selectedDate.toLocal().toString().split(' ').first}'),
                  ),
                  TextButton(onPressed: _pickDate, child: const Text('Select Date')),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _submitAlert,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDark
                        ? Colors.orange            // DARK MODE background
                        : const Color(0xFF1A2644), // LIGHT MODE navy
                    foregroundColor: isDark
                        ? Colors.black             // DARK MODE text
                        : Colors.white,            // LIGHT MODE text
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  child: _isSubmitting
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              isDark ? Colors.black : Colors.white,
                            ),
                          ),
                        )
                      : const Text(
                          'Submit Alert',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),

            ], // <-- closes children of Column
          ),
        ),
      ),
      bottomSheet: Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 56), // 56 for nav bar height
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Alert marker size on map'),
              Slider(
                value: _alertIconSize,
                min: 0.1,
                max: 1.5,
                divisions: 14,
                label: _alertIconSize.toStringAsFixed(2),
                onChanged: (v) async {
                  setState(() => _alertIconSize = v);
                  await alerts_ctl.AlertsSettings.setGlobalIconSize(v);
                },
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
