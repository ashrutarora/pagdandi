#!/usr/bin/env python3
"""Writes maps.json, the list of downloads the app shows. Usage: tools/list.py <packs folder> <release tag> <date>"""
import json, os, sys
folder, tag, date = sys.argv[1:4]
base = f"https://github.com/ashrutarora/pagdandi/releases/download/{tag}/"
def size(n): return os.path.getsize(os.path.join(folder, n))
def have(n): return os.path.exists(os.path.join(folder, n))
def tiles(i): return {"name": f"{i}.pmtiles", "url": base + f"{i}.pmtiles", "bytes": size(f"{i}.pmtiles"), "unpacked": size(f"{i}.pmtiles")}
def roads(i): return {"name": f"{i}.roads", "url": base + f"{i}.roads.lzfse", "bytes": size(f"{i}.roads.lzfse"), "unpacked": size(f"{i}.roads")}
regions = [("bengaluru", "Bengaluru", "The city and Nandi Hills. A small one to try first."),
           ("south", "South India and Goa", "Karnataka, Kerala, Tamil Nadu, Goa, Puducherry, Lakshadweep, and most of Andhra Pradesh and Telangana."),
           ("north", "North India", "Ladakh, Kashmir, Himachal, Uttarakhand, Punjab, Haryana, Delhi and north Rajasthan."),
           ("west", "West and central India", "Maharashtra, Gujarat, south Rajasthan and most of Madhya Pradesh."),
           ("east", "East and north-east India", "Bihar, Jharkhand, Odisha, Bengal, Sikkim, Assam and the north-east."),
           ("andaman", "Andaman and Nicobar", "All the islands.")]
out = [{"id": i, "name": n, "detail": d, "updated": date, "files": [tiles(i), roads(i)]} for i, n, d in regions if have(f"{i}.pmtiles") and have(f"{i}.roads.lzfse")]
if have("india.roads.lzfse") and all(have(f"{i}.pmtiles") for i, _, _ in regions):
    out.append({"id": "india", "name": "All of India", "detail": "For rides that cross regions. Large.", "updated": date, "files": [tiles(i) for i in ("south", "north", "west", "east", "andaman")] + [roads("india")]})
json.dump(out, open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "maps.json"), "w"), indent=1)
print([(p["id"], sum(f["bytes"] for f in p["files"]) // 1_000_000) for p in out])
