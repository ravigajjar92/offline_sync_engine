import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../log_entry.dart';

class LogTile extends StatelessWidget {
  const LogTile({super.key, required this.entry});

  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('HH:mm:ss');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(top: 6, right: 10),
            decoration:
                BoxDecoration(color: entry.color, shape: BoxShape.circle),
          ),
          SizedBox(
            width: 64,
            child: Text(
              df.format(entry.timestamp),
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: Colors.black54),
            ),
          ),
          Expanded(
            child: Text(
              entry.message,
              style: const TextStyle(fontSize: 13, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
