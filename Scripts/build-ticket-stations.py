"""Build the offline print-station index from a Wikidata Query Service JSON result.

P1378 is the China railway TMIS station code. Keep each distinct five-digit
value for a name: a station may have changed code, or two stations may share
a name. The editor asks for the code in these cases.
"""

import argparse
import json
import re
from collections import defaultdict
from pathlib import Path

QUERY = """SELECT ?item ?code ?name WHERE {
  ?item wdt:P1378 ?code; rdfs:label ?name .
  FILTER(LANG(?name) IN ("zh", "zh-hans", "zh-cn"))
}"""
TARGET = Path(__file__).resolve().parents[1] / "Web/station-directory/print-station-codes.json"


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=QUERY)
    parser.add_argument("results", type=Path, help="JSON response from query.wikidata.org/sparql")
    parser.add_argument("--date", required=True, help="date of the snapshot as YYYY-MM-DD")
    options = parser.parse_args()
    stations = defaultdict(set)
    for row in json.loads(options.results.read_text())["results"]["bindings"]:
        code = row["code"]["value"]
        if re.fullmatch(r"[0-9]{5}", code):
            name = row["name"]["value"].strip()
            # A qualified label is also indexed by its unqualified station name.
            short = re.split(r"\s*[(（]", name, maxsplit=1)[0].removesuffix("站")
            if short:
                stations[short].add(code)
    if len(stations) < 1000 or stations["陇南"] != {"45231"}:
        raise ValueError("Incomplete print-station query result")
    result = {
        "source": "Wikidata P1378 (CC0)",
        "date": options.date,
        "stations": {name: sorted(codes) for name, codes in sorted(stations.items())},
    }
    TARGET.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(f"{len(stations)} station names, {sum(len(codes) > 1 for codes in stations.values())} ambiguous")


if __name__ == "__main__":
    main()
