import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

class MapPickerPage extends StatefulWidget {
  const MapPickerPage({super.key});

  @override
  State<MapPickerPage> createState() => _MapPickerPageState();
}

class _MapPickerPageState extends State<MapPickerPage> {
  mapbox.MapboxMap? _mapController;

  @override
  void dispose() {
    // no-op
    super.dispose();
  }

  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    setState(() => _mapController = controller);
  }

  Future<Map<String, double>?> _selectCenter() async {
    try {
      // Try to read the camera state center. API may vary; handle errors.
      final camState = await _mapController?.camera.getCameraState();
      final center = camState?.center;
      if (center != null) {
        return {'lat': center.latitude, 'lon': center.longitude};
      }
    } catch (e) {
      // ignore - return null
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pick location')),
      body: Stack(
        children: [
          mapbox.MapWidget(
            onMapCreated: _onMapCreated,
          ),
          // crosshair
          const Center(
            child: Icon(Icons.place, size: 40, color: Colors.redAccent),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final picked = await _selectCenter();
          if (picked == null) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not read map center')));
            return;
          }
          Navigator.of(context).pop(picked);
        },
        label: const Text('Select this spot'),
        icon: const Icon(Icons.check),
      ),
    );
  }
}
