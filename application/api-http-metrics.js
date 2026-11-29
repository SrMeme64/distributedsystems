export const classifyHttpRequest = (requestUrl) => {
  let pathname;
  try {
    pathname = new URL(requestUrl, "http://localhost").pathname;
  } catch {
    return "other";
  }

  if (["/health", "/healthz", "/readyz"].includes(pathname)) {
    return "health";
  }
  if (pathname === "/products/cheapest") {
    return "catalog";
  }
  if (/^\/products\/[A-Za-z0-9-]+\/reviews$/.test(pathname)) {
    return "reviews";
  }
  if (pathname === "/cache/clear") {
    return "cache";
  }
  return pathname === "/" ? "root" : "other";
};

export const createApiHttpMetrics = (meter) => {
  const requests = meter.createCounter("api.http.server.requests", {
    description: "Completed API HTTP requests by route group and status class",
    unit: "{request}",
  });
  const duration = meter.createHistogram("api.http.server.duration", {
    description: "API HTTP request duration in seconds",
    unit: "s",
    advice: {
      explicitBucketBoundaries: [
        0.005, 0.01, 0.025, 0.05, 0.1, 0.2, 0.3, 0.5, 0.75, 1, 2.5, 5,
      ],
    },
  });

  return {
    recordRequest: (statusCode, durationSeconds, routeGroup) => {
      const attributes = {
        route_group: routeGroup,
        status_class: `${Math.floor(statusCode / 100)}xx`,
      };
      requests.add(1, attributes);
      duration.record(durationSeconds, attributes);
    },
  };
};
