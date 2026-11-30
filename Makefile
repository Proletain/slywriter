.PHONY: app run release clean
app:
	chmod +x scripts/build-app.sh && ./scripts/build-app.sh debug
run: app
	open dist/SlyWriter.app
release:
	chmod +x scripts/build-app.sh && ./scripts/build-app.sh release
clean:
	swift package clean && rm -rf dist