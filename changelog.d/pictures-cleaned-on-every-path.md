### Security

- A profile picture or logo sent without the built-in cropper is now cleaned of its location and camera details, or refused. If your app attaches pictures in its own code, a picture that can't be cleaned now fails validation, and an animated one becomes a still.
- An avatar or logo original from before stored files is no longer served to anyone until it is moved to encrypted storage. Until then, cropping starts from the current picture. If your app has older pictures, follow "Check older pictures before you rely on the privacy page" in Upgrade a Fork's Files.
