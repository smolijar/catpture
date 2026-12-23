.PHONY: app test run desktop

VERSION ?= 0.0.0

app:
	./Scripts/build-app

test:
	./Scripts/swift test

run: app
	open dist/Catpture.app

desktop:
	./Desktop/build "$(VERSION)"
