import 'package:flutter/material.dart';
import 'firebase_auth_service.dart';
import 'login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'widgets/taskbar.dart';
import 'map.dart';
import 'alerts_page.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _isLoading = false;
  String _userLabel = 'User';

  @override
  void initState() {
    super.initState();
    _loadUserLabel();
  }

  void _loadUserLabel() {
    final u = FirebaseAuthService.currentUser;
    String label = 'User';
    if (u != null) {
      if (u.displayName != null && u.displayName!.isNotEmpty) {
        label = u.displayName!;
      } else if (u.email != null && u.email!.isNotEmpty) {
        // use the email local-part before @ as the login name
        final email = u.email!;
        label = email.split('@').first;
      } else if (u.uid.isNotEmpty) {
        label = u.uid;
      }
    }
    setState(() => _userLabel = label);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Hello, $_userLabel', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _isLoading ? null : _logout,
              icon: const Icon(Icons.logout),
              label: _isLoading ? const CircularProgressIndicator() : const Text('Log out'),
            ),
          ],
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

    setState(() => _isLoading = true);
    await FirebaseAuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }
}
 
