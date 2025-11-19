import 'package:flutter/material.dart';
import 'favoriting.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Favorite Routes"),
      ),
      body: StreamBuilder(
        stream: FavoritesService.getFavoriteRoutes(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting)
            return const Center(child: CircularProgressIndicator());

          if (!snapshot.hasData || snapshot.data!.docs.isEmpty)
            return const Center(child: Text("No favorite routes yet"));

          final docs = snapshot.data!.docs;

          return ListView.separated(
            itemCount: docs.length,
            separatorBuilder: (_, __) => Divider(height: 1),
            itemBuilder: (context, i) {
              final data = docs[i].data();
              final routeName = data["name"] ?? "Unnamed Route";

              return ListTile(
                title: Text(routeName),
                subtitle: Text(
                  "Start: ${data['start']['lat']}, ${data['start']['lon']}\n"
                  "End:   ${data['end']['lat']}, ${data['end']['lon']}"
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red),
                  onPressed: () =>
                      FavoritesService.deleteFavorite(docs[i].id),
                ),
                onTap: () {
                  Navigator.pop(context, data); // Return selected route
                },
              );
            },
          );
        },
      ),
    );
  }
}
