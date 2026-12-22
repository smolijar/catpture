.PHONY: app test run

app:
	./Scripts/build-app

test:
	./Scripts/swift test

run: app
	open dist/Catpture.app
