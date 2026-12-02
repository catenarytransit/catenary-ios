#!/bin/sh

# Xcode Cloud runs non-interactively, so it can never show the
# "Trust & Enable" prompt for Swift package macros (MapLibreSwiftMacrosImpl,
# MockableMacro). Skip the fingerprint validation that triggers that prompt.
defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidation -bool YES
defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES
