import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

import 'main.dart' show StudentTokenPage;

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: Preview()));
}

class Preview extends StatefulWidget {
  const Preview({super.key});
  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  bool scanned = false;
  int id = 1;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Container(
            color: const Color(0xff153656),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            child: const Text(
              'H360   /   OFFLINE DEMO     •     No valid meal tokens',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white),
            ),
          ),
          Expanded(
            child: StudentTokenPage(
              key: ValueKey(id),
              netId: 'DEMO',
              hostelId: 'preview',
              readStatus: () async => {
                '_status': 200,
                'status': 'open',
                'counter_id': 'demo-$id',
              },
              readScan: (_) async => {
                '_status': 200,
                'scanned': scanned,
                'meal_type': 'veg',
                'scanned_epoch': DateTime.now().millisecondsSinceEpoch ~/ 1000,
              },
            ),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              FilledButton(
                onPressed: scanned
                    ? null
                    : () => setState(() {
                        scanned = true;
                        id++;
                      }),
                child: const Text('Simulate scan'),
              ),
              TextButton(
                onPressed: () => setState(() {
                  scanned = false;
                  id++;
                }),
                child: const Text('Reset demo'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
