"""Synthetic check for the private app.

Runs inside the VPC, so it tests the same path a developer uses: private DNS
(Cloud Map) -> security group -> Fargate task. Metrics are emitted with the
CloudWatch Embedded Metric Format, so the function needs no cloudwatch:PutMetricData
permission and no extra network path; CloudWatch Logs extracts them.
"""
import json
import os
import time
import urllib.error
import urllib.request

TARGET_URL = os.environ["TARGET_URL"]
NAMESPACE = os.environ.get("METRIC_NAMESPACE", "QuadSci/Probe")
TIMEOUT = float(os.environ.get("TIMEOUT_SECONDS", "5"))


def _emit(available: int, latency_ms: float, status: int) -> None:
    print(json.dumps({
        "_aws": {
            "Timestamp": int(time.time() * 1000),
            "CloudWatchMetrics": [{
                "Namespace": NAMESPACE,
                "Dimensions": [["Target"]],
                "Metrics": [
                    {"Name": "Availability", "Unit": "Count"},
                    {"Name": "LatencyMs", "Unit": "Milliseconds"},
                ],
            }],
        },
        "Target": TARGET_URL,
        "Availability": available,
        "LatencyMs": latency_ms,
        "StatusCode": status,
    }))


def handler(event, context):
    start = time.monotonic()
    status = 0
    try:
        with urllib.request.urlopen(TARGET_URL, timeout=TIMEOUT) as resp:
            status = resp.status
    except urllib.error.HTTPError as exc:
        status = exc.code
    except Exception as exc:  # DNS failure, timeout, connection refused
        print(f"probe error: {exc!r}")

    latency_ms = round((time.monotonic() - start) * 1000, 1)
    _emit(1 if status == 200 else 0, latency_ms, status)
    return {"status": status, "latency_ms": latency_ms}
