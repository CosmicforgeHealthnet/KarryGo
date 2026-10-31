import 'package:flutter/material.dart';
import '../../../journey/ui/journey_review_form.dart';
import '../../state/dispatch_booking_controller.dart';

class DispatchReviewView extends StatelessWidget {
  const DispatchReviewView({
    super.key,
    required this.controller,
    required this.state,
  });
  final DispatchBookingController controller;
  final DispatchBookingState state;
  @override
  Widget build(BuildContext context) => JourneyReviewForm(
    rating: state.reviewRating,
    review: state.reviewText,
    recommend: state.recommendsRider,
    onRating: controller.setReviewRating,
    onReview: controller.setReviewText,
    onRecommend: controller.setRecommendsRider,
    onSubmit: controller.submitReview,
    onSkip: controller.skipReview,
    busy: state.isLoading,
    error: state.error,
    delivery: true,
    rider: true,
  );
}
