
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';

import '../../../../core/theme/app_colors.dart';
import '../controllers/post_controller.dart';

class CreatePostPage extends StatefulWidget {
  final PostController controller;

  const CreatePostPage({super.key, required this.controller});

  @override
  State<CreatePostPage> createState() => _CreatePostPageState();
}

class _CreatePostPageState extends State<CreatePostPage> {
  final TextEditingController captionController =
      TextEditingController();

  final ImagePicker picker = ImagePicker();
  final ImageCropper cropper = ImageCropper();

  File? selectedImage;
  bool isPublishing = false;

  Future<void> pickImage() async {
    try {
      final image = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
        maxWidth: 3000,
      );

      if (image == null || !mounted) return;

      final cropped = await cropper.cropImage(
        sourcePath: image.path,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 92,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Adjust Post Image',
            toolbarColor: AppColors.background,
            toolbarWidgetColor: AppColors.mint,
            backgroundColor: AppColors.background,
            activeControlsWidgetColor: AppColors.mint,
            lockAspectRatio: false,
            initAspectRatio: CropAspectRatioPreset.original,
            aspectRatioPresets: [
              CropAspectRatioPreset.original,
              CropAspectRatioPreset.square,
              CropAspectRatioPreset.ratio4x3,
              CropAspectRatioPreset.ratio16x9,
              CropAspectRatioPreset.ratio3x2,
            ],
          ),
          IOSUiSettings(
            title: 'Adjust Post Image',
            aspectRatioLockEnabled: false,
            resetAspectRatioEnabled: true,
            aspectRatioPickerButtonHidden: false,
            aspectRatioPresets: [
              CropAspectRatioPreset.original,
              CropAspectRatioPreset.square,
              CropAspectRatioPreset.ratio4x3,
              CropAspectRatioPreset.ratio16x9,
              CropAspectRatioPreset.ratio3x2,
            ],
          ),
        ],
      );

      if (cropped == null || !mounted) return;

      setState(() {
        selectedImage = File(cropped.path);
      });
    } catch (e) {
      showMessage('Could not select or edit image: $e');
    }
  }

  Future<void> publishPost() async {
    if (selectedImage == null) {
      showMessage('Please select an image first.');
      return;
    }

    setState(() => isPublishing = true);

    try {
      await widget.controller.createPost(
        caption: captionController.text.trim(),
        mediaPath: selectedImage!.path,
        mediaType: 'image',
      );

      if (!mounted) return;

      setState(() {
        isPublishing = false;
        selectedImage = null;
        captionController.clear();
      });

      showMessage('Your post has been published!');
    } catch (e) {
      if (!mounted) return;

      setState(() => isPublishing = false);
      showMessage('Failed to publish post: $e');
    }
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    captionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: const Text(
          'CREATE POST',
          style: TextStyle(
            color: AppColors.ivory,
            fontWeight: FontWeight.bold,
            letterSpacing: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: isPublishing ? null : publishPost,
            child: const Text(
              'PUBLISH',
              style: TextStyle(
                color: AppColors.mint,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Share your moment',
              style: TextStyle(
                color: AppColors.ivory,
                fontSize: 23,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Create something worth sharing.',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 25),
            GestureDetector(
              onTap: isPublishing ? null : pickImage,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 250),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppColors.surfaceLight,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: AppColors.mint.withValues(alpha: 0.4),
                  ),
                ),
                child: selectedImage != null
                    ? Image.file(
                        selectedImage!,
                        fit: BoxFit.contain,
                      )
                    : const SizedBox(
                        height: 320,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_photo_alternate_outlined,
                              color: AppColors.mint,
                              size: 55,
                            ),
                            SizedBox(height: 15),
                            Text(
                              'Select an image',
                              style: TextStyle(
                                color: AppColors.ivory,
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            SizedBox(height: 7),
                            Text(
                              'Tap here to select and crop',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
            if (selectedImage != null) ...[
              const SizedBox(height: 10),
              Center(
                child: OutlinedButton.icon(
                  onPressed: isPublishing ? null : pickImage,
                  icon: const Icon(Icons.crop),
                  label: const Text('Change image / crop again'),
                ),
              ),
            ],
            const SizedBox(height: 25),
            const Text(
              'Caption',
              style: TextStyle(
                color: AppColors.ivory,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: captionController,
              maxLines: 5,
              maxLength: 500,
              style: const TextStyle(color: AppColors.ivory),
              decoration: InputDecoration(
                hintText: 'Write something about your post...',
                hintStyle: const TextStyle(color: AppColors.muted),
                filled: true,
                fillColor: AppColors.surfaceLight,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 25),
            SizedBox(
              width: double.infinity,
              height: 55,
              child: ElevatedButton(
                onPressed: isPublishing ? null : publishPost,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.mint,
                  foregroundColor: AppColors.background,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: isPublishing
                    ? const CircularProgressIndicator()
                    : const Text(
                        'Publish Post',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
