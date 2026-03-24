import 'package:flutter/material.dart';
import '../services/rating_service.dart';

class StarRatingWidget extends StatefulWidget {
  final String siteId;
  final Color color;
  final double size;
  final bool enabled;
  final VoidCallback? onRatingChanged;

  const StarRatingWidget({
    super.key,
    required this.siteId,
    this.color = Colors.black,
    this.size = 32.0,
    this.enabled = true,
    this.onRatingChanged,
  });

  @override
  State<StarRatingWidget> createState() => _StarRatingWidgetState();
}

class _StarRatingWidgetState extends State<StarRatingWidget> {
  final RatingService _ratingService = RatingService();
  int _currentRating = 0;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadCurrentRating();
  }

  Future<void> _loadCurrentRating() async {
    try {
      final rating = await _ratingService.getUserRating(widget.siteId);
      if (mounted) {
        setState(() {
          _currentRating = rating ?? 0;
          _isLoading = false;
        });
      }
    } catch (e) {
      print('Error loading rating: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _setRating(int rating) async {
    if (!widget.enabled) return;
    
    // Optimistically update UI
    setState(() {
      _currentRating = rating;
    });

    try {
      final success = await _ratingService.setUserRating(widget.siteId, rating);
      
      if (!success && mounted) {
        // Revert on failure
        setState(() {
          _currentRating = 0;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('FAILED TO SAVE RATING'),
            backgroundColor: Colors.red,
          ),
        );
      } else if (success) {
        // Show success feedback
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('RATED $rating STAR${rating != 1 ? 'S' : ''}'),
              backgroundColor: Colors.green,
              duration: const Duration(seconds: 1),
            ),
          );
          
          // Notify parent widget if callback provided
          widget.onRatingChanged?.call();
        }
      }
    } catch (e) {
      print('Error setting rating: $e');
      if (mounted) {
        // Revert on error
        setState(() {
          _currentRating = 0;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR SAVING RATING'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return SizedBox(
        width: widget.size * 5 + 16, // 5 stars + padding
        height: widget.size,
        child: Center(
          child: SizedBox(
            width: widget.size * 0.6,
            height: widget.size * 0.6,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(widget.color),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(5, (index) {
        final starNumber = index + 1;
        final isFilled = starNumber <= _currentRating;
        
        return GestureDetector(
          onTap: widget.enabled ? () => _setRating(starNumber) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Icon(
              isFilled ? Icons.star : Icons.star_border,
              color: widget.enabled 
                ? (isFilled ? Colors.amber : widget.color) 
                : (isFilled ? Colors.amber.withOpacity(0.5) : widget.color.withOpacity(0.5)),
              size: widget.size,
            ),
          ),
        );
      }),
    );
  }
}
