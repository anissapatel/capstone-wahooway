import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_auth_service.dart';
import 'login_page.dart';
import 'widgets/taskbar.dart';
import 'map.dart';
import 'alerts_page.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _formKey = GlobalKey<FormState>();

  // Controllers / fields
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _birthdayCtrl = TextEditingController(); // read-only display (yyyy-mm-dd)

  DateTime? _birthday;
  String? _gender; // 'Female', 'Male', 'Non-binary', 'Prefer not to say', 'Other'
  String? _photoUrl;

  bool _saving = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final user = FirebaseAuthService.currentUser;
    if (user == null) {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }

    // Prefill from Auth
    _emailCtrl.text = user.email ?? '';
    _nameCtrl.text = _bestLabelFromAuth(user);

    // Try loading Firestore profile
    try {
      final snap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (snap.exists) {
        final data = snap.data()!;
        // name (displayName preferred from doc if set)
        final displayName = (data['displayName'] as String?)?.trim();
        if (displayName != null && displayName.isNotEmpty) _nameCtrl.text = displayName;

        // phone
        final phone = data['phone'] as String?;
        if (phone != null) _phoneCtrl.text = phone;

        // photo
        final photo = data['photoURL'] as String?;
        _photoUrl = photo ?? user.photoURL;

        // gender
        _gender = data['gender'] as String?;

        // birthday
        final bday = data['birthday'];
        if (bday is Timestamp) {
          _birthday = bday.toDate();
        } else if (bday is String && bday.isNotEmpty) {
          // if stored as ISO string
          _birthday = DateTime.tryParse(bday);
        }
        if (_birthday != null) {
          _birthdayCtrl.text = _fmtYMD(_birthday!);
        }
      } else {
        // no doc yet — still show Auth photo if present
        _photoUrl = user.photoURL;
      }
    } catch (_) {
      // ignore load errors; user can still edit
      _photoUrl = user.photoURL;
    }

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  String _bestLabelFromAuth(user) {
    final displayName = (user.displayName ?? '').trim();
    if (displayName.isNotEmpty) return displayName;
    final email = (user.email ?? '').trim();
    if (email.isNotEmpty) return email.split('@').first;
    return user.uid;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _birthdayCtrl.dispose();
    super.dispose();
  }

  // --------------------
  // Pick & upload avatar
  // --------------------
  Future<void> _pickAndUploadPhoto() async {
    final user = FirebaseAuthService.currentUser;
    if (user == null) return;

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
      if (picked == null) return;

      setState(() => _saving = true);

      final file = File(picked.path);
      final ref = FirebaseStorage.instance.ref().child('users/${user.uid}/profile.jpg');
      final task = await ref.putFile(file);
      final url = await task.ref.getDownloadURL();

      // Save to Firestore + Auth
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'photoURL': url,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await FirebaseAuthService.updateAuthProfile(photoURL: url);

      if (!mounted) return;
      setState(() {
        _photoUrl = url;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Photo updated')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Photo upload failed: $e')));
    }
  }

  // --------------
  // Save profile
  // --------------
  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final user = FirebaseAuthService.currentUser;
    if (user == null) return;

    setState(() => _saving = true);

    try {
      final data = <String, dynamic>{
        'displayName': _nameCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'gender': _gender,
        'photoURL': _photoUrl,
        'updatedAt': FieldValue.serverTimestamp(),
      };

      // Store birthday: as Timestamp (preferred)
      if (_birthday != null) {
        data['birthday'] = Timestamp.fromDate(_birthday!);
      } else {
        data['birthday'] = null; // clears existing if any (merge true keeps other keys)
      }

      // Upsert Firestore
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set(data, SetOptions(merge: true));

      // Keep Firebase Auth displayName in sync
      await FirebaseAuthService.updateAuthProfile(displayName: _nameCtrl.text.trim());

      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved ✅')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }

  // --------------
  // Pick birthday
  // --------------
  Future<void> _pickBirthday() async {
    final initial = _birthday ?? DateTime(2000, 1, 1);
    final first = DateTime(1900, 1, 1);
    final last = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      helpText: 'Select your birthday',
    );
    if (picked != null) {
      setState(() {
        _birthday = picked;
        _birthdayCtrl.text = _fmtYMD(picked);
      });
    }
  }

  String _fmtYMD(DateTime d) {
    // yyyy-mm-dd (no intl dependency)
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
    // (We store Timestamp; this is just for display)
  }

  // --------------
  // Logout
  // --------------
  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Log out')),
        ],
      ),
    );
    if (confirm != true) return;

    await FirebaseAuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  // Logo on the left and avatar to its right (side-by-side)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Logo
                        Image.asset(
                          'assets/WahooWayBlue.png',
                          height: 60,
                        ),
                        const SizedBox(width: 20),
                        // Avatar with edit (to the right of the logo)
                        Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            CircleAvatar(
                              radius: 56,
                              backgroundImage: _photoUrl != null ? NetworkImage(_photoUrl!) : null,
                              child: _photoUrl == null ? const Icon(Icons.person, size: 48) : null,
                            ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: FloatingActionButton.small(
                                onPressed: _saving ? null : _pickAndUploadPhoto,
                                tooltip: 'Change photo',
                                child: const Icon(Icons.edit),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Email (read-only)
                  TextFormField(
                    controller: _emailCtrl,
                    readOnly: true,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.email),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Name
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      prefixIcon: Icon(Icons.person),
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter your name' : null,
                  ),
                  const SizedBox(height: 12),

                  // Phone number
                  TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Phone number',
                      prefixIcon: Icon(Icons.phone),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Birthday picker (read-only text field)
                  TextFormField(
                    controller: _birthdayCtrl,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'Birthday',
                      prefixIcon: const Icon(Icons.cake),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.calendar_today),
                        onPressed: _pickBirthday,
                        tooltip: 'Pick a date',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                    onTap: _pickBirthday,
                  ),
                  const SizedBox(height: 12),

                  // Gender dropdown
                  DropdownButtonFormField<String>(
                    value: _gender,
                    decoration: const InputDecoration(
                      labelText: 'Gender',
                      prefixIcon: Icon(Icons.badge),
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Female', child: Text('Female')),
                      DropdownMenuItem(value: 'Male', child: Text('Male')),
                      DropdownMenuItem(value: 'Non-binary', child: Text('Non-binary')),
                      DropdownMenuItem(value: 'Prefer not to say', child: Text('Prefer not to say')),
                      DropdownMenuItem(value: 'Other', child: Text('Other')),
                    ],
                    onChanged: (val) => setState(() => _gender = val),
                  ),
                  const SizedBox(height: 20),

                  // Save + Logout
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _saving ? null : _save,
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.save),
                          label: Text(_saving ? 'Saving...' : 'Save'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: _saving ? null : _logout,
                    icon: const Icon(Icons.logout),
                    label: const Text('Log out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: Taskbar(currentIndex: 0, onTap: (idx) async {
        // Order [Profile, Map, Alerts] => Profile index 0
        if (idx == 0) return; // already on profile
        if (idx == 1) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const MapScreen()));
        } else if (idx == 2) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const AlertsPage()));
        }
      }),
    );
  }
}
