#!/bin/bash

set -euo pipefail

# Configuration
TARGET_URL="${TARGET_URL:-http://localhost:3000}"
OUTPUT_DIR="load-test-results"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)

mkdir -p "$OUTPUT_DIR"

echo "=== Load Testing Suite ==="
echo "Target: $TARGET_URL"
echo "Output: $OUTPUT_DIR"
echo "Timestamp: $TIMESTAMP"
echo ""

# Check if target is reachable
if ! curl -s -f "$TARGET_URL/health" > /dev/null; then
    echo "❌ Target URL is not reachable: $TARGET_URL"
    exit 1
fi

echo "✅ Target is reachable"
echo ""

# Run k6 tests
if command -v k6 &> /dev/null; then
    echo "Running k6 load test..."
    k6 run \
        --out json="$OUTPUT_DIR/k6-results-$TIMESTAMP.json" \
        --summary-export="$OUTPUT_DIR/k6-summary-$TIMESTAMP.json" \
        basic-load-test.js

    echo "k6 test complete"
    echo ""
else
    echo "⚠  k6 not installed, skipping k6 tests"
fi

# Run Apache Bench
if command -v ab &> /dev/null; then
    echo "Running Apache Bench test..."
    ab -n 10000 -c 100 -g "$OUTPUT_DIR/ab-gnuplot-$TIMESTAMP.tsv" \
        "$TARGET_URL/fast" > "$OUTPUT_DIR/ab-results-$TIMESTAMP.txt"

    echo "Apache Bench test complete"
    echo ""
else
    echo "⚠  Apache Bench not installed, skipping ab tests"
fi

# Run wrk
if command -v wrk &> /dev/null; then
    echo "Running wrk benchmark..."
    wrk -t4 -c100 -d30s -s wrk-test.lua "$TARGET_URL" \
        > "$OUTPUT_DIR/wrk-results-$TIMESTAMP.txt"

    echo "wrk test complete"
    echo ""
else
    echo "⚠  wrk not installed, skipping wrk tests"
fi

echo "=== All tests complete ==="
echo "Results saved to: $OUTPUT_DIR/"
