-- Load testing script for wrk

wrk.method = "GET"
wrk.headers["Content-Type"] = "application/json"

-- Track response times
response_times = {}
request_count = 0
error_count = 0

-- Called once per request
request = function()
  request_count = request_count + 1
  return wrk.format(nil, "/fast")
end

-- Called for each response
response = function(status, headers, body)
  if status ~= 200 then
    error_count = error_count + 1
  end
end

-- Called at end of test
done = function(summary, latency, requests)
  io.write("=====================================\n")
  io.write("Load Test Results\n")
  io.write("=====================================\n")
  io.write(string.format("Requests: %d\n", summary.requests))
  io.write(string.format("Duration: %.2fs\n", summary.duration / 1000000))
  io.write(string.format("Errors: %d (%.2f%%)\n", error_count, (error_count / request_count) * 100))
  io.write(string.format("Requests/sec: %.2f\n", summary.requests / (summary.duration / 1000000)))
  io.write("=====================================\n")
  io.write(string.format("Latency (ms)\n"))
  io.write(string.format("  Min:     %.2f\n", latency.min / 1000))
  io.write(string.format("  Max:     %.2f\n", latency.max / 1000))
  io.write(string.format("  Mean:    %.2f\n", latency.mean / 1000))
  io.write(string.format("  Stdev:   %.2f\n", latency.stdev / 1000))
  io.write(string.format("  P50:     %.2f\n", latency:percentile(50) / 1000))
  io.write(string.format("  P90:     %.2f\n", latency:percentile(90) / 1000))
  io.write(string.format("  P95:     %.2f\n", latency:percentile(95) / 1000))
  io.write(string.format("  P99:     %.2f\n", latency:percentile(99) / 1000))
  io.write("=====================================\n")
end
