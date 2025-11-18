import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firebase_auth_service.dart';
import 'login_page.dart';
import 'widgets/taskbar.dart';
import 'widgets/wahoo_logo.dart';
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
  final _usernameCtrl = TextEditingController();
  final _fullNameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _birthdayCtrl = TextEditingController(); // read-only (yyyy-mm-dd)

  DateTime? _birthday;
  String? _routingPreference;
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
      Navigator.of(context)
          .pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }

    _emailCtrl.text = user.email ?? '';
    _usernameCtrl.text = _bestLabelFromAuth(user);

    try {
      final snap =
          await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (snap.exists) {
        final data = snap.data()!;

        // username (fallback to displayName if old docs)
        final username = (data['username'] as String?)?.trim();
        final displayName = (data['displayName'] as String?)?.trim();
        if (username != null && username.isNotEmpty) {
          _usernameCtrl.text = username;
        } else if (displayName != null && displayName.isNotEmpty) {
          _usernameCtrl.text = displayName;
        }

        // full name
        final fullName = (data['fullName'] as String?)?.trim();
        if (fullName != null && fullName.isNotEmpty) {
          _fullNameCtrl.text = fullName;
        }

        // phone
        final phone = data['phone'] as String?;
        if (phone != null) _phoneCtrl.text = phone;

        // photo
        final photo = data['photoURL'] as String?;
        _photoUrl = photo ?? user.photoURL;

        // routing preference (default to wheelchair if not set)
        _routingPreference = data['routingPreference'] as String? ?? 'wheelchair';

        // birthday
        final bday = data['birthday'];
        if (bday is Timestamp) {
          _birthday = bday.toDate();
        } else if (bday is String && bday.isNotEmpty) {
          _birthday = DateTime.tryParse(bday);
        }
        if (_birthday != null) {
          _birthdayCtrl.text = _fmtYMD(_birthday!);
        }
      } else {
        _photoUrl = user.photoURL;
        // New user: default routing preference to wheelchair
        _routingPreference = 'wheelchair';
      }
    } catch (_) {
      _photoUrl = user.photoURL;
      // On error, default to wheelchair
      _routingPreference = 'wheelchair';
    }
    
    // Ensure routingPreference is set (default to wheelchair)
    if (_routingPreference == null) {
      _routingPreference = 'wheelchair';
    }

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  String _bestLabelFromAuth(User user) {
    final displayName = (user.displayName ?? '').trim();
    if (displayName.isNotEmpty) return displayName;
    final email = (user.email ?? '').trim();
    if (email.isNotEmpty) return email.split('@').first;
    return user.uid;
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _fullNameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _birthdayCtrl.dispose();
    super.dispose();
  }

  // -------------- Save profile --------------
  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final user = FirebaseAuthService.currentUser;
    if (user == null) return;

    setState(() => _saving = true);

    try {
      final username = _usernameCtrl.text.trim();
      final fullName = _fullNameCtrl.text.trim();

      final data = <String, dynamic>{
        'username': username,
        'fullName': fullName.isEmpty ? null : fullName,
        'displayName': username, // legacy field
        'phone': _phoneCtrl.text.trim(),
        'routingPreference': _routingPreference ?? 'wheelchair',
        'photoURL': _photoUrl,
        'updatedAt': FieldValue.serverTimestamp(),
      };

      if (_birthday != null) {
        data['birthday'] = Timestamp.fromDate(_birthday!);
      } else {
        data['birthday'] = null;
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set(data, SetOptions(merge: true));

      final authDisplay =
          fullName.isNotEmpty ? fullName : (username.isNotEmpty ? username : null);
      if (authDisplay != null) {
        await FirebaseAuthService.updateAuthProfile(displayName: authDisplay);
      }

      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Profile saved ✅')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }

  // -------------- Change password --------------
  Future<void> _showChangePasswordDialog() async {
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final outerCtx = context;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        bool submitting = false;

        return StatefulBuilder(
          builder: (ctx, setStateDialog) {
            Future<void> submit() async {
              if (submitting) return;
              if (!formKey.currentState!.validate()) return;

              setStateDialog(() => submitting = true);
              try {
                final user = FirebaseAuth.instance.currentUser;
                if (user == null) {
                  Navigator.of(ctx).pop();
                  ScaffoldMessenger.of(outerCtx).showSnackBar(
                    const SnackBar(content: Text('You are not signed in.')),
                  );
                  return;
                }

                final newPassword = newCtrl.text.trim();
                await user.updatePassword(newPassword);

                if (!mounted) return;
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(outerCtx).showSnackBar(
                  const SnackBar(content: Text('Password updated ✅')),
                );
              } on FirebaseAuthException catch (e) {
                String msg = 'Could not change password.';
                if (e.code == 'weak-password') {
                  msg = 'Password must be at least 6 characters.';
                } else if (e.code == 'requires-recent-login') {
                  msg =
                      'For security, please log out and log back in, then try again.';
                }
                setStateDialog(() => submitting = false);
                ScaffoldMessenger.of(outerCtx).showSnackBar(
                  SnackBar(content: Text(msg)),
                );
              } catch (e) {
                setStateDialog(() => submitting = false);
                ScaffoldMessenger.of(outerCtx).showSnackBar(
                  SnackBar(content: Text('Error: $e')),
                );
              }
            }

            return AlertDialog(
              title: const Text('Change password'),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: newCtrl,
                      obscureText: true,
                      decoration:
                          const InputDecoration(labelText: 'New password'),
                      validator: (v) {
                        final value = v ?? '';
                        if (value.isEmpty) return 'Enter a new password';
                        if (value.length < 6) {
                          return 'Password must be at least 6 characters.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: confirmCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                          labelText: 'Confirm new password'),
                      validator: (v) {
                        if (v == null || v.isEmpty) {
                          return 'Please confirm your password';
                        }
                        if (v != newCtrl.text) {
                          return 'Passwords do not match';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: submitting ? null : submit,
                  child: submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Change'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // -------------- Pick birthday --------------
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
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  // -------------- Logout --------------
  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Log out')),
        ],
      ),
    );
    if (confirm != true) return;

    await FirebaseAuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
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
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Center(
                      child: const WahooLogo(height: 80),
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

                  // Username
                  TextFormField(
                    controller: _usernameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      prefixIcon: Icon(Icons.person),
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Please enter a username'
                        : null,
                  ),
                  const SizedBox(height: 12),

                  // Full Name
                  TextFormField(
                    controller: _fullNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Full Name',
                      prefixIcon: Icon(Icons.badge),
                      border: OutlineInputBorder(),
                    ),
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

                  // Birthday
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

                  // Routing preference
                  DropdownButtonFormField<String>(
                    value: _routingPreference ?? 'wheelchair',
                    decoration: const InputDecoration(
                      labelText: 'Routing preference',
                      prefixIcon: Icon(Icons.route),
                      border: OutlineInputBorder(),
                      helperText: 'Choose how you prefer to navigate routes',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'wheelchair',
                        child: Text('Wheelchair'),
                      ),
                      DropdownMenuItem(
                        value: 'crutches',
                        child: Text('Crutches / Low limitations'),
                      ),
                      DropdownMenuItem(
                        value: 'normal',
                        child: Text('Normal walking'),
                      ),
                    ],
                    onChanged: (val) => setState(() => _routingPreference = val),
                  ),
                  const SizedBox(height: 20),

                  // Save
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _saving ? null : _save,
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.save),
                          label: Text(_saving ? 'Saving...' : 'Save'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Change password
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _showChangePasswordDialog,
                    icon: const Icon(Icons.lock_reset),
                    label: const Text('Change password'),
                  ),
                  const SizedBox(height: 12),

                  // Log out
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
        if (idx == 0) return;
        if (idx == 1) {
          Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const MapScreen()));
        } else if (idx == 2) {
          Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const AlertsPage()));
        }
      }),
    );
  }
}
