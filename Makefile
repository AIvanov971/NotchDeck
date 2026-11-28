APP := build/NotchDeck.app

.PHONY: build test app run previews clean

build:
	swift build

test:
	swift test

app:
	Scripts/bundle.sh

run: app
	-pkill -x NotchDeck
	open $(APP)

previews: app
	$(APP)/Contents/MacOS/NotchDeck --render-previews docs/screenshots

clean:
	rm -rf .build build
