# Keep this free of the database, credentials and translations: the image build boots without them.
Rails.application.config.after_initialize { PolicyDocument.load_descriptions }
