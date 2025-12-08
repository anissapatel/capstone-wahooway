import 'package:flutter/material.dart';
import '../services/favoriting.dart';

/// Displays a list of the user's saved favorite routes.
/// Users can tap a favorite to select it for navigation or delete it from their collection.
class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Favorite Locations"),
      ),
      body: StreamBuilder(
        stream: FavoritesService.getFavoriteRoutes(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return const Center(child: Text("No favorite locations yet"));
          }

          final docs = snapshot.data!.docs;

          return ListView.separated(
            itemCount: docs.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final data = docs[i].data();
              final locationName = data["name"] ?? "Unnamed Location";

              return ListTile(
                title: Text(locationName),
                trailing: IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red),
                  onPressed: () =>
                      FavoritesService.deleteFavorite(docs[i].id),
                ),
                onTap: () {
                  Navigator.pop(context, data); // Return selected location to caller
                },
              );
            },
          );
        },
      ),
    );
  }
}
