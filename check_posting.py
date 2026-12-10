"""Race two independent HTTP clients against a fresh operation ID."""
import concurrent.futures
import json
import threading
import uuid
from urllib.request import Request, urlopen
from pathlib import Path

body = json.loads(Path("contract/fixtures/operations.json").read_text())["vectors"][0]["request"]
body["operation_id"] = str(uuid.uuid4())
barrier = threading.Barrier(2)

def submit(_):
    request = Request("http://127.0.0.1:18302/api/operations",
                      data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    barrier.wait(timeout=10)
    with urlopen(request, timeout=10) as response:
        return response.status, json.load(response)

with concurrent.futures.ThreadPoolExecutor(2) as pool:
    results = list(pool.map(submit, range(2)))
assert sorted(status for status, _ in results) == [200, 201], results
assert results[0][1] == results[1][1]
print("Concurrent identical submissions returned one 201 and one 200 with identical receipts")
