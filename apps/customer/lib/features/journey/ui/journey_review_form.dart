import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';

class JourneyReviewForm extends StatefulWidget {
  const JourneyReviewForm({
    super.key,
    required this.rating,
    required this.review,
    required this.recommend,
    required this.onRating,
    required this.onReview,
    required this.onRecommend,
    required this.onSubmit,
    required this.onSkip,
    this.busy = false,
    this.error,
    this.delivery = false,
    this.rider = false,
  });
  final int rating;
  final String review;
  final bool? recommend;
  final ValueChanged<int> onRating;
  final ValueChanged<String> onReview;
  final ValueChanged<bool> onRecommend;
  final VoidCallback onSubmit, onSkip;
  final bool busy, delivery, rider;
  final String? error;
  @override
  State<JourneyReviewForm> createState() => _JourneyReviewFormState();
}

class _JourneyReviewFormState extends State<JourneyReviewForm> {
  late final _review = TextEditingController(text: widget.review);
  @override
  void dispose() {
    _review.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: widget.delivery
        ? 'Delivered. How did it go?'
        : 'You have arrived. How was it?',
    subtitle: 'A moment of your time helps make the next trip better.',
    onBack: widget.onSkip,
    action: 'Send review',
    onAction: widget.rating > 0
        ? () {
            widget.onReview(_review.text);
            widget.onSubmit();
          }
        : null,
    busy: widget.busy,
    footer: TextButton(
      onPressed: widget.busy ? null : widget.onSkip,
      child: const Text('Maybe next time', style: TextStyle(fontSize: 16)),
    ),
    children: [
      const Center(child: CustomerOutcomeArt()),
      const SizedBox(height: 28),
      JourneyCard(
        child: Column(
          children: [
            Text(
              'Your experience matters.',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.bold,
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                for (var star = 1; star <= 5; star++)
                  Expanded(
                    child: Semantics(
                      selected: widget.rating >= star,
                      child: IconButton(
                        tooltip: '$star ${star == 1 ? 'star' : 'stars'}',
                        onPressed: widget.busy
                            ? null
                            : () => widget.onRating(star),
                        icon: CustomerIcon(
                          CustomerSymbol.star,
                          size: 36,
                          color: customerColor(
                            context,
                            widget.rating >= star
                                ? const Color(0xFFA86E17)
                                : const Color(0xFFBBCAC1),
                            role: CustomerColorRole.foreground,
                          ),
                          accent: customerColor(
                            context,
                            widget.rating >= star
                                ? const Color(0xFFE8B654)
                                : const Color(0xFFECF1EE),
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              widget.rating == 0
                  ? 'Tap a star to rate your experience.'
                  : [
                      '',
                      'Could be much better',
                      'Room to improve',
                      'It was okay',
                      'A good experience',
                      'That was excellent',
                    ][widget.rating.clamp(0, 5)],
              style: customerTextStyle(context, journeyBody),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      const SizedBox(height: 26),
      JourneyField(
        label: 'Anything you would like to share?',
        hint: 'Tell us what went well or what we could improve.',
        controller: _review,
        maxLines: 4,
        onChanged: widget.onReview,
      ),
      const SizedBox(height: 26),
      JourneyHeading(
        widget.rider
            ? 'Would you choose this rider again?'
            : 'Would you choose this driver again?',
      ),
      const SizedBox(height: 14),
      JourneyChoice(
        title: 'Yes, I would',
        subtitle: 'I would be happy to book again',
        symbol: CustomerSymbol.check,
        selected: widget.recommend == true,
        onTap: () => widget.onRecommend(true),
      ),
      const SizedBox(height: 12),
      JourneyChoice(
        title: 'Not this time',
        subtitle: 'There is room for a better experience',
        symbol: CustomerSymbol.person,
        selected: widget.recommend == false,
        onTap: () => widget.onRecommend(false),
      ),
      if (widget.error != null) ...[
        const SizedBox(height: 20),
        JourneyNotice(widget.error!, tone: JourneyTone.error),
      ],
    ],
  );
}
