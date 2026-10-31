import 'package:flutter/material.dart';
import '../../../journey/ui/journey_review_form.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingReviewView extends StatelessWidget {
  const HaulingReviewView({
    super.key,
    required this.controller,
    required this.state,
  });
  final HaulingBookingController controller;
  final HaulingBookingState state;
  @override
  Widget build(BuildContext context) => JourneyReviewForm(
    rating: state.reviewRating,
    review: state.reviewText,
    recommend: state.recommendsDriver,
    onRating: controller.setReviewRating,
    onReview: controller.setReviewText,
    onRecommend: controller.setRecommendsDriver,
    onSubmit: controller.submitReview,
    onSkip: controller.skipReview,
    busy: state.isLoading,
    error: state.error,
    delivery: true,
  );
}
