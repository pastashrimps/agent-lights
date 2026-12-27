.PHONY: check test package screenshots format
check: test package
	python3 Tools/audit.py

test:
	swift test

package:
	python3 Tools/package.py

screenshots:
	mkdir -p .build Docs/Images
	swiftc -swift-version 5 -module-cache-path .build/Modules \
	    Sources/AgentLights/Core/*.swift Sources/AgentLights/UI/*.swift \
	    Tools/ReleasePNG.swift Tools/Screenshots.swift -o .build/screenshots
	TZ=UTC .build/screenshots

format:
	swift format --in-place --recursive Sources Tests Tools
