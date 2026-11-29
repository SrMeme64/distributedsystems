import assert from "node:assert/strict";
import test from "node:test";
import { classifyHttpRequest, createApiHttpMetrics } from "./api-http-metrics.js";

test("classifies requests into bounded route groups and separates health probes", () => {
  assert.equal(classifyHttpRequest("/healthz"), "health");
  assert.equal(classifyHttpRequest("/readyz"), "health");
  assert.equal(classifyHttpRequest("/products/cheapest?sort=price"), "catalog");
  assert.equal(classifyHttpRequest("/products/sku-123/reviews"), "reviews");
  assert.equal(classifyHttpRequest("/products/another-sku/reviews"), "reviews");
  assert.equal(classifyHttpRequest("/unmatched/path"), "other");
  assert.equal(classifyHttpRequest("http://[invalid"), "other");
});

test("records request count and duration with low-cardinality labels", () => {
  const recorded = [];
  const meter = {
    createCounter: (name, options) => ({
      add: (value, attributes) => recorded.push({ name, options, value, attributes }),
    }),
    createHistogram: (name, options) => ({
      record: (value, attributes) => recorded.push({ name, options, value, attributes }),
    }),
  };
  const metrics = createApiHttpMetrics(meter);

  metrics.recordRequest(503, 0.25, "catalog");

  assert.deepEqual(recorded, [
    {
      name: "api.http.server.requests",
      options: {
        description: "Completed API HTTP requests by route group and status class",
        unit: "{request}",
      },
      value: 1,
      attributes: { route_group: "catalog", status_class: "5xx" },
    },
    {
      name: "api.http.server.duration",
      options: {
        description: "API HTTP request duration in seconds",
        unit: "s",
        advice: {
          explicitBucketBoundaries: [
            0.005, 0.01, 0.025, 0.05, 0.1, 0.2, 0.3, 0.5, 0.75, 1, 2.5, 5,
          ],
        },
      },
      value: 0.25,
      attributes: { route_group: "catalog", status_class: "5xx" },
    },
  ]);
});
