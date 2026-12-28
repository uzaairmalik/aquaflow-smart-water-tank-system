import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import '../../config/theme_config.dart';

class LoadingIndicator extends StatelessWidget {
  final double width;
  final double height;
  final double borderRadius;

  const LoadingIndicator({
    super.key,
    this.width = double.infinity,
    this.height = 100,
    this.borderRadius = 16,
  });

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surface,
      highlightColor: AppColors.primary,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
      ),
    );
  }
}

class DashboardLoading extends StatelessWidget {
  const DashboardLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return const SingleChildScrollView(
      padding: EdgeInsets.all(20),
      child: Column(
        children: [
          LoadingIndicator(height: 200),
          SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: LoadingIndicator(height: 80)),
              SizedBox(width: 12),
              Expanded(child: LoadingIndicator(height: 80)),
            ],
          ),
          SizedBox(height: 16),
          LoadingIndicator(height: 60),
        ],
      ),
    );
  }
}

class ChartLoading extends StatelessWidget {
  const ChartLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return const LoadingIndicator(height: 200);
  }
}