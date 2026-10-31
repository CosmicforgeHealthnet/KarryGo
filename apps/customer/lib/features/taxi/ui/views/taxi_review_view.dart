import 'package:flutter/material.dart';
import '../../../journey/ui/journey_review_form.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiReviewView extends StatelessWidget {
  const TaxiReviewView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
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
    delivery: false,
  );
}
