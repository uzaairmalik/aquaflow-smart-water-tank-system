class Validators {
  static String? validateTds(String? value) {
    if (value == null || value.isEmpty) {
      return 'TDS value is required';
    }
    final tds = double.tryParse(value);
    if (tds == null) {
      return 'Please enter a valid number';
    }
    if (tds < 0 || tds > 10000) {
      return 'TDS must be between 0 and 10000';
    }
    return null;
  }

  static String? validateTurbidity(String? value) {
    if (value == null || value.isEmpty) {
      return 'Turbidity value is required';
    }
    final turbidity = double.tryParse(value);
    if (turbidity == null) {
      return 'Please enter a valid number';
    }
    if (turbidity < 0 || turbidity > 1000) {
      return 'Turbidity must be between 0 and 1000';
    }
    return null;
  }

  static String? validatePercentage(String? value) {
    if (value == null || value.isEmpty) {
      return 'Percentage is required';
    }
    final percent = double.tryParse(value);
    if (percent == null) {
      return 'Please enter a valid number';
    }
    if (percent < 0 || percent > 100) {
      return 'Percentage must be between 0 and 100';
    }
    return null;
  }

  static bool isValidEmail(String email) {
    final regex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
    return regex.hasMatch(email);
  }

  static bool isValidDeviceId(String id) {
    return id.isNotEmpty && id.length >= 8;
  }
}