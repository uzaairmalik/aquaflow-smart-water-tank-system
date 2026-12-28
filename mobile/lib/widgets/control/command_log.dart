import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../config/theme_config.dart';
import '../../models/pump_command.dart';

class CommandLog extends StatelessWidget {
  final List<PumpCommand> commands;

  const CommandLog({super.key, required this.commands});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'COMMAND LOG',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 16),
          if (commands.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'No commands sent yet',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
            )
          else
            ...commands.take(5).map((cmd) => _buildCommandItem(cmd)),
        ],
      ),
    );
  }

  Widget _buildCommandItem(PumpCommand command) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: _getCommandColor(command.command).withAlpha(26),
              shape: BoxShape.circle,
            ),
            child: Icon(
              command.command == PumpCommandType.on
                  ? Icons.power
                  : Icons.power_off,
              color: _getCommandColor(command.command),
              size: 16,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  command.displayText,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      command.statusText,
                      style: TextStyle(
                        color: command.confirmed
                            ? AppColors.accent
                            : AppColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                    if (command.responseTimeMs != null) ...[
                      Text(
                        ' · ${command.responseTimeMs}ms',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Text(
            DateFormat('HH:mm').format(command.timestamp),
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Color _getCommandColor(PumpCommandType type) {
    return type == PumpCommandType.on ? AppColors.accent : AppColors.danger;
  }
}