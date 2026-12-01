.PHONY: app run run-private release dmg clean
app:
	chmod +x scripts/build-app.sh && ./scripts/build-app.sh debug
run: app
	open dist/SlyWriter.app
run-private: app
	launchctl setenv SLYWRITER_ENABLE_PRIVATE_PROVIDER 1 && open dist/SlyWriter.app
release:
	chmod +x scripts/build-app.sh && ./scripts/build-app.sh release
dmg:
	chmod +x scripts/build-app.sh scripts/make-dmg.sh && ./scripts/make-dmg.sh
clean:
	swift package clean && rm -rf dist
