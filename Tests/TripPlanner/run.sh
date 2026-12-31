#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
test_binary=$(mktemp -t catenary-planner-tests.XXXXXX)
trap 'rm -f "$test_binary"' EXIT
swiftc catenary-ios/Features/TripPlanner/DirectionsModels.swift \
  catenary-ios/Features/TripPlanner/DirectionsGeometry.swift \
  catenary-ios/Features/TripPlanner/DirectionsPresentation.swift \
  catenary-ios/Features/TransitBranding/NationalRailUtils.swift \
  catenary-ios/Features/Map/Configuration/LayerSettings.swift \
  catenary-ios/Features/TripPlanner/DirectionsStreaming.swift \
  catenary-ios/SingleTripModels.swift \
  catenary-ios/Features/Map/Models/ContextStopLabels.swift \
  catenary-ios/SearchHistoryStore.swift \
  catenary-ios/Features/TripPlanner/JourneyTripInfo.swift \
  catenary-ios/Features/TripPlanner/JourneyGuidanceTiming.swift \
  catenary-ios/Features/TripPlanner/JourneyTransferFocus.swift \
  Tests/TripPlanner/main.swift -o "$test_binary"
"$test_binary"
