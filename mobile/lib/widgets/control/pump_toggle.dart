import 'package:flutter/material.dart';
import '../../config/theme_config.dart';
import '../../models/pump_command.dart';

class PumpToggle extends StatelessWidget {
  final bool isPumpOn;
  final bool loading;
  final Function(PumpCommandType) onCommand;

  const PumpToggle({
    super.key,
    required this.isPumpOn,
    required this.loading,
    required this.onCommand,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildPrimaryButton(),
        const SizedBox(height: 12),
        _buildSecondaryButton(),
      ],
    );
  }

  Widget _buildPrimaryButton() {
    final isOn = isPumpOn;
    final commandType = isOn ? PumpCommandType.off : PumpCommandType.on;
    final label = isOn ? 'TURN PUMP OFF' : 'TURN PUMP ON';

    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: loading ? null : () => onCommand(commandType),
        style: ElevatedButton.styleFrom(
          backgroundColor: isOn ? AppColors.danger : AppColors.accent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          elevation: 4,
        ),
        child: loading
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
      ),
    );
  }

  Widget _buildSecondaryButton() {
    final isOn = isPumpOn;
    final commandType = isOn ? PumpCommandType.on : PumpCommandType.off;
    final label = isOn ? 'Turn Pump ON' : 'Turn Pump OFF';

    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton(
        onPressed: loading ? null : () => onCommand(commandType),
        style: OutlinedButton.styleFrom(
          foregroundColor: isOn ? AppColors.accent : AppColors.danger,
          side: BorderSide(
            color: isOn ? AppColors.accent : AppColors.danger,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}