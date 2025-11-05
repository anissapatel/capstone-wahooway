// import 'dart:async';
// import 'package:flutter/material.dart';
// import 'package:cloud_firestore/cloud_firestore.dart';
// import 'widgets/taskbar.dart';
// import 'map.dart';
// import 'profile_page.dart';
// import 'firebase_auth_service.dart';
// import 'map_picker.dart';

// class AlertsPage extends StatefulWidget {
//   const AlertsPage({super.key});

//   @override
//   State<AlertsPage> createState() => _AlertsPageState();
// }

// class _AlertsPageState extends State<AlertsPage> {
//   final _formKey = GlobalKey<FormState>();
//   final TextEditingController _titleController = TextEditingController();
//   final TextEditingController _descController = TextEditingController();
//   final TextEditingController _locationController = TextEditingController();
//   final TextEditingController _latController = TextEditingController();
//   final TextEditingController _lonController = TextEditingController();
//   DateTime _selectedDate = DateTime.now();
//   bool _isSubmitting = false;
//   double? _pickedLat;
//   double? _pickedLon;

//   @override
//   void dispose() {
//     _titleController.dispose();
//     _descController.dispose();
//     _locationController.dispose();
//     _latController.dispose();
//     _lonController.dispose();
//     super.dispose();
//   }

//   Future<void> _pickDate() async {
//     final now = DateTime.now();
//     final picked = await showDatePicker(
//       context: context,
//       initialDate: _selectedDate,
//       firstDate: DateTime(now.year - 5),
//       lastDate: DateTime(now.year + 5),
//     );
//     if (picked != null) setState(() => _selectedDate = picked);
//   }

//   Future<void> _submitAlert() async {
//     if (!_formKey.currentState!.validate()) return;
//     setState(() => _isSubmitting = true);
//     final title = _titleController.text.trim();
//     final desc = _descController.text.trim();
//     final location = _locationController.text.trim();
//     final uid = FirebaseAuthService.currentUser?.uid;
//     final email = FirebaseAuthService.currentUser?.email;

//     // If the user is not signed in but your Firestore rules require auth,
//     // bail early with a helpful message instead of attempting the write.
//     if (uid == null) {
//       if (mounted) {
//         ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You must be signed in to submit an alert.')));
//         setState(() => _isSubmitting = false);
//       }
//       debugPrint('Attempted to submit alert while not signed in');
//       return;
//     }

//     // If the explicit lat/lon fields were filled in, use them (they take precedence
//     // over any previously-picked coordinates). This allows manual entry for testing.
//     if (_latController.text.trim().isNotEmpty && _lonController.text.trim().isNotEmpty) {
//       final lat = double.tryParse(_latController.text.trim());
//       final lon = double.tryParse(_lonController.text.trim());
//       if (lat != null && lon != null) {
//         _pickedLat = lat;
//         _pickedLon = lon;
//       }
//     }

//     try {
//       final doc = {
//         'title': title,
//         'description': desc,
//         'specificLocation': location,
//         'reportedDate': Timestamp.fromDate(_selectedDate),
//         'createdAt': FieldValue.serverTimestamp(),
//         'reporterUid': uid,
//         'reporterEmail': email,
//       };
//       // include coords if available
//       if (_pickedLat != null && _pickedLon != null) {
//         doc['locationCoords'] = GeoPoint(_pickedLat!, _pickedLon!);
//       }
//       // Add a debug print so we can see progress in logs.
//       // Wrap the add call with a timeout so the UI doesn't spin forever
//       // if the Firestore SDK hangs for any reason.
//       debugPrint('Submitting alert to Firestore: ${doc['title']}');
//       // Debug: print current auth info and payload so we can troubleshoot permission errors
//       try {
//         debugPrint('Submitting as uid: $uid, email: $email');
//         final token = await FirebaseAuthService.currentUser?.getIdToken();
//         debugPrint('ID token present: ${token != null}');
//       } catch (t) {
//         debugPrint('Error fetching ID token: $t');
//       }
//       debugPrint('Document payload: $doc');
//       final ref = await FirebaseFirestore.instance
//           .collection('alerts')
//           .add(doc)
//           .timeout(const Duration(seconds: 15));
//       debugPrint('Firestore add returned: ${ref.id}');
//       if (!mounted) return;
//       // Show a bottom MaterialBanner saying the report was sent, then auto-hide it.
//       final messenger = ScaffoldMessenger.of(context);
//       messenger.showMaterialBanner(
//         MaterialBanner(
//           content: const Text('Report sent'),
//           actions: [
//             TextButton(
//               onPressed: () => messenger.hideCurrentMaterialBanner(),
//               child: const Text('DISMISS'),
//             ),
//           ],
//         ),
//       );
//       // also auto-hide after 3 seconds
//       Future.delayed(const Duration(seconds: 3), () {
//         if (mounted) ScaffoldMessenger.of(context).hideCurrentMaterialBanner();
//       });
//       _formKey.currentState!.reset();
//       // Clear controllers and reset internal state
//       _locationController.text = '';
//       _latController.text = '';
//       _lonController.text = '';
//       setState(() {
//         _selectedDate = DateTime.now();
//         _pickedLat = null;
//         _pickedLon = null;
//       });
//     } catch (e) {
//       // Distinguish timeout errors for clearer user feedback
//       final errMsg = e is TimeoutException
//           ? 'Submission timed out: Firestore did not respond within 15 seconds.'
//           : 'Submission failed: $e';
//       debugPrint(errMsg);
//       if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errMsg)));
//     } finally {
//       if (mounted) setState(() => _isSubmitting = false);
//     }
//   }

//   @override
//   Widget build(BuildContext context) {
//     return Scaffold(
//       appBar: AppBar(title: const Text('Alerts')),
//       body: SingleChildScrollView(
//         padding: const EdgeInsets.all(16.0),
//         child: Form(
//           key: _formKey,
//           child: Column(
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//               // Show current auth state so testers can confirm they're signed in
//               Builder(builder: (context) {
//                 final user = FirebaseAuthService.currentUser;
//                 return Padding(
//                   padding: const EdgeInsets.only(bottom: 12.0),
//                   child: Row(
//                     mainAxisAlignment: MainAxisAlignment.spaceBetween,
//                     children: [
//                       Expanded(
//                         child: Text(
//                           user == null ? 'Not signed in' : 'Signed in as: ${user.email ?? user.uid}',
//                           style: const TextStyle(fontWeight: FontWeight.w600),
//                         ),
//                       ),
//                       TextButton(
//                         onPressed: () async {
//                           if (FirebaseAuthService.currentUser == null) {
//                             // go to login page
//                             if (mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LoginPage()));
//                           } else {
//                             await FirebaseAuthService.signOut();
//                             if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Signed out')));
//                             setState(() {});
//                           }
//                         },
//                         child: Text(FirebaseAuthService.currentUser == null ? 'Sign in' : 'Sign out'),
//                       ),
//                     ],
//                   ),
//                 );
//               }),
//               TextFormField(
//                 controller: _titleController,
//                 decoration: const InputDecoration(labelText: 'Report Title'),
//                 validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter a title' : null,
//               ),
//               const SizedBox(height: 12),
//               TextFormField(
//                 controller: _descController,
//                 decoration: const InputDecoration(labelText: 'Report Description'),
//                 maxLines: 4,
//                 validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter a description' : null,
//               ),
//               const SizedBox(height: 12),
//               TextFormField(
//                 controller: _locationController,
//                 decoration: InputDecoration(
//                   labelText: 'Specific Location (optional)',
//                   suffixIcon: IconButton(
//                     icon: const Icon(Icons.map),
//                     tooltip: 'Pick on map',
//                     onPressed: () async {
//                       // open map picker
//                               final res = await Navigator.of(context).push<Map<String, double>>(MaterialPageRoute(builder: (_) => const MapPickerPage()));
//                               if (res != null) {
//                                 final lat = res['lat']!;
//                                 final lon = res['lon']!;
//                                 _pickedLat = lat;
//                                 _pickedLon = lon;
//                                 _locationController.text = '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';
//                                 // populate explicit lat/lon fields so users can see/edit them
//                                 _latController.text = lat.toString();
//                                 _lonController.text = lon.toString();
//                                 setState(() {});
//                               }
//                     },
//                   ),
//                 ),
//                 // Location is optional for testing; allow empty values
//                 validator: (v) => null,
//               ),
//                       const SizedBox(height: 12),
//                       Row(
//                         children: [
//                           Expanded(
//                             child: TextFormField(
//                               controller: _latController,
//                               decoration: const InputDecoration(labelText: 'Latitude (optional)'),
//                               keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
//                               validator: (v) {
//                                 if (v == null || v.trim().isEmpty) return null;
//                                 final d = double.tryParse(v.trim());
//                                 if (d == null) return 'Invalid latitude';
//                                 if (d < -90 || d > 90) return 'Latitude must be between -90 and 90';
//                                 return null;
//                               },
//                             ),
//                           ),
//                           const SizedBox(width: 12),
//                           Expanded(
//                             child: TextFormField(
//                               controller: _lonController,
//                               decoration: const InputDecoration(labelText: 'Longitude (optional)'),
//                               keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
//                               validator: (v) {
//                                 if (v == null || v.trim().isEmpty) return null;
//                                 final d = double.tryParse(v.trim());
//                                 if (d == null) return 'Invalid longitude';
//                                 if (d < -180 || d > 180) return 'Longitude must be between -180 and 180';
//                                 return null;
//                               },
//                             ),
//                           ),
//                         ],
//                       ),
//               const SizedBox(height: 12),
//               Row(
//                 children: [
//                   Expanded(child: Text('Date: ${_selectedDate.toLocal().toString().split(' ').first}')),
//                   TextButton(onPressed: _pickDate, child: const Text('Select Date')),
//                 ],
//               ),
//               const SizedBox(height: 20),
//               SizedBox(
//                 width: double.infinity,
//                 child: ElevatedButton(
//                   onPressed: _isSubmitting ? null : _submitAlert,
//                   child: _isSubmitting ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Submit Alert'),
//                 ),
//               ),
//             ],
//           ),
//         ),
//       ),
//       bottomNavigationBar: Taskbar(currentIndex: 2, onTap: (idx) async {
//         // Order [Profile, Map, Alerts] => Alerts index 2
//         if (idx == 2) return; // already on alerts
//         if (idx == 0) {
//           Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const ProfilePage()));
//         } else if (idx == 1) {
//           Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const MapScreen()));
//         }
//       }),
//     );
//   }
// }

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

    final uid = FirebaseAuthService.currentUser?.uid;
    final email = FirebaseAuthService.currentUser?.email;

    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be signed in to submit an alert.')),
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
      };

      await FirebaseFirestore.instance
          .collection('alerts')
          .add(doc)
          .timeout(const Duration(seconds: 10));

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Alert submitted')),
      );

      _formKey.currentState!.reset();
      _locationController.clear();
      _pickedLat = null;
      _pickedLon = null;
      setState(() => _selectedDate = DateTime.now());

    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      setState(() => _isSubmitting = false);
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
                        _locationController.text = "${_pickedLat!.toStringAsFixed(6)}, ${_pickedLon!.toStringAsFixed(6)}";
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

