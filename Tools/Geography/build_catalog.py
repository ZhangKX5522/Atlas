#!/usr/bin/env python3
"""Regenerate the offline atlas from pinned, checksum-verified publisher releases."""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import sqlite3
import struct
import subprocess
import unicodedata

import shapefile
import shapely
from shapely.geometry import MultiPolygon, Point, shape

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "Atlas/Resources/Geography"
SOURCES = {
    "countries.zip": (
        "https://naturalearth.s3.amazonaws.com/5.1.1/10m_cultural/ne_10m_admin_0_countries.zip",
        "ce1ac7036499a0edd641fbc093cd209a98f96a49d2eca8480aaacad35138a7f6"),
    "places.zip": (
        "https://naturalearth.s3.amazonaws.com/5.1.2/10m_cultural/ne_10m_populated_places.zip",
        "cd149186f03d2603e0410da399b980a4357d0ac32d3a2305a49ed3dffcc41d7b"),
    "prefectures.gpkg": (
        "https://zenodo.org/records/22179207/files/T2026_prefecture.gpkg?download=1",
        "6a35915313444d4e669fdc147eade4eb50d67489c38c00f340d871baa624ad85"),
}

CONTINENTS = {"Africa": "非洲", "Asia": "亚洲", "Europe": "欧洲", "North America": "北美洲",
              "South America": "南美洲", "Oceania": "大洋洲", "Antarctica": "南极洲"}
# Natural Earth assigns these to 'Seven seas'. Group remote islands with their geographic region.
ISLAND_CONTINENTS = {"ATF": "南极洲", "SYC": "非洲", "HMD": "南极洲", "SHN": "非洲",
                     "MUS": "非洲", "IOT": "亚洲", "MDV": "亚洲", "SGS": "南极洲", "CLP": "北美洲"}
COUNTRY_NAMES = {"CHN": ("中国", "China"), "KOR": ("韩国", "South Korea"),
                 "PRK": ("朝鲜", "North Korea"), "TWN": ("台湾", "Taiwan"),
                 "PGA": ("南沙群岛", "Spratly Islands"), "USA": ("美国", "United States"),
                 "RUS": ("俄罗斯", "Russia")}
ALIASES = {"USA": ["美国", "US", "USA", "United States of America", "America"],
           "GBR": ["UK", "Great Britain"], "KOR": ["Korea"], "ARE": ["阿联酋", "UAE"],
           "CHN": ["PRC", "中国大陆"], "NLD": ["Holland"], "HKG": ["Hong Kong"], "MAC": ["Macao"]}
# Common English spellings/prefecture seats that differ from mechanical Mandarin transliteration.
PREFECTURE_NAMES = {"652900":"Aksu", "653100":"Kashgar", "653200":"Hotan", "654300":"Altay",
                    "650100":"Ürümqi", "150100":"Hohhot", "540100":"Lhasa", "540200":"Shigatse",
                    "540300":"Chamdo", "540400":"Nyingchi", "540500":"Shannan", "540600":"Nagqu",
                    "542500":"Ngari", "513200":"Ngawa", "513300":"Garzê", "652800":"Bayingolin",
                    "653000":"Kizilsu", "632800":"Haixi", "632700":"Yushu", "532900":"Dali",
                    "533400":"Diqing", "532800":"Xishuangbanna", "654000":"Ili", "533100":"Dehong",
                    "152900":"Alxa", "152500":"Xilingol", "152200":"Hinggan", "610100":"Xi’an"}
PLACE_NAMES = {"New York": "纽约", "San Francisco":"旧金山", "Los Angeles":"洛杉矶", "Kyoto":"京都",
               "Tokyo":"东京", "Seoul":"首尔", "Paris":"巴黎", "London":"伦敦", "Singapore":"新加坡",
               "Hong Kong":"香港", "Macau":"澳门", "Rome":"罗马", "Melbourne":"墨尔本"}


def get_sources(cache):
    cache.mkdir(parents=True, exist_ok=True)
    for name, (url, digest) in SOURCES.items():
        path = cache / name
        if not path.exists():
            temporary = cache / (name + ".download")
            subprocess.run(["curl", "--fail", "--location", "--retry", "3", "--output", str(temporary), url], check=True)
            temporary.replace(path)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Source changed or incomplete: {path}. Remove file to fetch a fresh copy.")


def strings(*values):
    return list(dict.fromkeys(s for s in values if isinstance(s, str) and s.strip() and s != "-99"))


def folded(text):
    return "".join(c.lower() for c in unicodedata.normalize("NFKD", text or "") if c.isalnum())


def geo_point(p):
    return {"longitude": round(p.x, 5), "latitude": round(p.y, 5)}


def polygon_parts(geometry):
    if geometry.geom_type == "Polygon":
        return [geometry] if not geometry.is_empty else []
    if hasattr(geometry, "geoms"):
        return [p for piece in geometry.geoms for p in polygon_parts(piece)]
    return []


def interior_point(geometry, candidate=None):
    if candidate is not None and geometry.covers(candidate):
        return candidate
    return max(polygon_parts(geometry), key=lambda p: p.area).representative_point()


def national_data(cache):
    countries, native_codes = {}, {}
    for item in shapefile.Reader(str(cache / "countries.zip")).iterShapeRecords():
        row = item.record.as_dict()
        native_id = row["ADM0_A3"]
        country_id = row["ISO_A3"] if row["ISO_A3"] != "-99" else native_id
        native_codes[native_id] = country_id
        assert country_id not in countries
        geometry = shape(item.shape.__geo_interface__)
        if not geometry.is_valid:
            geometry = MultiPolygon(polygon_parts(shapely.make_valid(geometry)))
        name, english = COUNTRY_NAMES.get(country_id, (row["NAME_ZH"] or row["NAME_EN"], row["NAME_EN"] or row["ADMIN"]))
        continent = CONTINENTS.get(row["CONTINENT"]) or ISLAND_CONTINENTS[country_id]
        aliases = strings(row["NAME_ZHT"], row["NAME"], row["NAME_LONG"], row["ADMIN"], row["NAME_EN"],
                          row["NAME_ZH"], row["ISO_A2"], *ALIASES.get(country_id, []))
        # Correct a conflicting Natural Earth NAME_EN/NAME_ZH join on the Spratly Islands record.
        if country_id == "PGA":
            aliases = ["Spratly Is.", "南沙群島"]
        center = interior_point(geometry, Point(row["LABEL_X"], row["LABEL_Y"]))
        countries[country_id] = dict(id=country_id, name=name, englishName=english, countryID=country_id,
                                     continent=continent, kind="country", center=geo_point(center),
                                     aliases=aliases, rank=int(row["LABELRANK"]), geometry=geometry)
    return countries, native_codes


def place_data(cache, countries, native_codes):
    cities, mainland = [], []
    country_ids = list(countries)
    countries_at = shapely.STRtree([countries[k]["geometry"] for k in country_ids])
    # In this release the mainland of Norway includes Svalbard and the New Zealand map unit
    # includes Tokelau. A geometry check below is mandatory for both crosswalks.
    gazetteer_to_parent = {"SJM": "NOR", "TKL": "NZL"}
    unresolved = []
    for item in shapefile.Reader(str(cache / "places.zip")).iterShapeRecords():
        row = item.record.as_dict()
        source_id = row["ADM0_A3"]
        country_id = native_codes.get(source_id, source_id if source_id in countries else gazetteer_to_parent.get(source_id))
        point = Point(item.shape.points[0])
        containing = [country_ids[i] for i in countries_at.query(point, predicate="within")]
        if not country_id or (containing and country_id not in containing) or (source_id in gazetteer_to_parent and country_id not in containing):
            unresolved.append(row["NAME"])
            continue
        english = row["NAME_EN"] or row["NAME"] or row["NAMEASCII"]
        name = row["NAME_ZH"] or english
        # Use localized short forms only for the associated metropolis, avoiding homonym overrides.
        if row["SCALERANK"] <= 3:
            name = PLACE_NAMES.get(row["NAME"], name)
        aliases = strings(row["NAMEASCII"], row["NAME"], row["NAMEALT"], row["NAME_ZHT"], row["NAME_ZH"],
                          row["NAME_JA"] if country_id == "JPN" else "",
                          row["NAME_KO"] if country_id == "KOR" else "")
        city = dict(id=f"NE-{row['NE_ID']}", name=name, englishName=english, countryID=country_id,
                    regionID=country_id, coordinate=geo_point(point), subdivision=row["ADM1NAME"] or None,
                    aliases=aliases, rank=int(row["SCALERANK"]))
        if country_id == "CHN":
            mainland.append(city)
        else:
            cities.append(city)
    return cities, mainland, unresolved


def prefecture_data(cache, china, mainland):
    db = sqlite3.connect(f"file:{cache / 'prefectures.gpkg'}?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    rows = db.execute("SELECT * FROM T2026_prefecture ORDER BY code").fetchall()
    db.close()
    areas = {}
    duplicates = set()
    city_points = [(c, Point(c["coordinate"]["longitude"], c["coordinate"]["latitude"])) for c in mainland]
    tree = shapely.STRtree([p for _, p in city_points])
    for row in rows:
        code = row["code"]
        if code.startswith(("71", "81", "82")):
            continue
        payload = row["geom"]
        envelope_width = [0, 32, 48, 48, 64][(payload[3] >> 1) & 7]
        geometry = shapely.from_wkb(payload[8 + envelope_width:])
        # Clip to the parent map unit so conflicting border/coast conventions cannot fill a neighbor.
        geometry = shapely.intersection(geometry, china["geometry"])
        parts = polygon_parts(geometry)
        if not parts:
            raise ValueError(f"No land intersection for {code}")
        geometry = MultiPolygon(parts)
        name, english = row["地名"], PREFECTURE_NAMES.get(code, row["ENG_NAME"])
        aliases = strings(row["ENG_NAME"], row["VAR_NAME"], row["曾用名"])
        short = name.removesuffix("市").removesuffix("地区").removesuffix("盟")
        # Match a gazetteer seat only when both its name and actual point agree with the polygon.
        keys = {folded(n) for n in strings(short, english, row["ENG_NAME"])}
        matches = []
        for index in tree.query(geometry, predicate="covers"):
            c, p = city_points[index]
            if any(folded(n.removesuffix("市")) in keys for n in [c["name"], c["englishName"], *c["aliases"]]):
                matches.append((c, p))
        matches.sort(key=lambda pair: (pair[0]["rank"], pair[0]["id"]))
        candidate = None
        if matches:
            candidate = matches[0][1]
            duplicates.update(c["id"] for c, _ in matches)
            aliases.extend(matches[0][0]["aliases"])
        center = interior_point(geometry, candidate)
        region_id = "CN-" + code
        areas[region_id] = dict(id=region_id, name=name, englishName=english, countryID="CHN",
                                continent="亚洲", kind="prefecture", center=geo_point(center),
                                subdivision=row["省级"], aliases=strings(*aliases, short), rank=3, geometry=geometry)
    # Secondary localities remain separate stops and inherit their confirmed polygon id.
    index = shapely.STRtree([a["geometry"] for a in areas.values()])
    ids = list(areas)
    resolved = []
    for city, point in city_points:
        if city["id"] in duplicates:
            continue
        matches = index.query(point, predicate="within")
        if len(matches) == 1:
            region_id = ids[matches[0]]
            city["regionID"] = region_id
            city["subdivision"] = areas[region_id]["name"]
            resolved.append(city)
    return areas, resolved, len(duplicates), len(mainland) - len(duplicates) - len(resolved)


def simplify(regions, tolerance):
    # Shared-arc simplification maintains common borders. The cleaned source coverage occasionally
    # has microscopic, unsnapped edges; the input features stay distinct and are never dissolved.
    return list(shapely.coverage_simplify([r["geometry"] for r in regions], tolerance=tolerance))


def encode_geometry(output, geom, coarse):
    parts = sorted(polygon_parts(geom), key=lambda p: -p.area)
    if coarse and parts:
        parts = [parts[0], *(p for p in parts[1:] if p.area >= 0.006)]
    rings_by_part = []
    for part in parts:
        rings = []
        for ring in [part.exterior, *part.interiors]:
            quantized = [(round(x*100000), round(y*100000)) for x, y in ring.coords]
            if len(set(quantized)) < 3:
                continue
            rings.append(quantized)
        if rings:
            rings_by_part.append(rings)
    if not rings_by_part:
        raise ValueError("A map region lost its last polygon")
    output.write(struct.pack("<I", len(rings_by_part)))
    count = 0
    for rings in rings_by_part:
        output.write(struct.pack("<I", len(rings)))
        for ring in rings:
            output.write(struct.pack("<I", len(ring)))
            output.write(b"".join(struct.pack("<ii", x, y) for x, y in ring))
            count += len(ring)
    return count


def encode_assets(cache, stage):
    countries, native = national_data(cache)
    cities, mainland, unresolved = place_data(cache, countries, native)
    prefectures, secondary, duplicates, unmatched = prefecture_data(cache, countries["CHN"], mainland)
    cities += secondary
    assert len(countries) == 258 and len(prefectures) == 369
    assert len({c["id"] for c in cities}) == len(cities)
    world = sorted(countries.values(), key=lambda r: r["id"])
    china = sorted(prefectures.values(), key=lambda r: r["id"])
    regions = world + china
    counts = collections.Counter()
    imprint_rings = {}
    with (stage / "AtlasBoundaries.atlasgeo").open("wb") as output:
        output.write(b"ATLASG01" + struct.pack("<I", len(regions)))
        for group, detail, coarse in [(world, .0025, .14), (china, .004, .055)]:
            fine_geometries = simplify(group, detail)
            coarse_geometries = simplify(group, coarse)
            for region, fine, small in zip(group, fine_geometries, coarse_geometries):
                # An entire microstate may become a triangle even at the map's detailed
                # tolerance. Keep the original ring for its independently scaled imprint.
                parts = polygon_parts(fine)
                if len(parts) == 1 and len(parts[0].exterior.coords) == 4:
                    original = polygon_parts(region["geometry"])
                    if len(original) == 1 and not original[0].interiors and len(original[0].exterior.coords) > 4:
                        imprint_rings[region["id"]] = [geo_point(Point(p)) for p in original[0].exterior.coords]
                identifier = region["id"].encode("ascii")
                output.write(bytes([len(identifier)]) + identifier)
                counts["detailPoints"] += encode_geometry(output, fine, False)
                counts["overviewPoints"] += encode_geometry(output, small, True)
    (stage / "AtlasImprintRings.json").write_text(json.dumps(imprint_rings, separators=(",", ":")), encoding="utf-8")
    for record in [*regions, *cities]:
        # Normalize once during atlas production instead of transforming thousands of names at launch.
        full_names = [record["name"], record["englishName"], record["id"], *record.pop("aliases")]
        record["terms"] = sorted({folded(n) for n in full_names if folded(n)})
    metadata = {"version": 1, "regions": [{k:v for k,v in r.items() if k != "geometry"} for r in regions],
                "cities": sorted(cities, key=lambda c: c["id"])}
    (stage / "AtlasGazetteer.json").write_text(json.dumps(metadata, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(json.dumps(dict(countries=len(world), mainlandAreas=len(china), cities=len(cities),
                          duplicateMainlandSeatsConsolidated=duplicates, unmatchedMainlandPointsExcluded=unmatched, conflictingCountryPointsExcluded=unresolved, **counts), indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    options = parser.parse_args()
    cache = options.cache.resolve()
    destination = options.output.resolve()
    get_sources(cache)
    destination.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix=".atlas-geography-", dir=destination) as work:
        stage = Path(work)
        encode_assets(cache, stage)
        for resource in stage.iterdir():
            resource.replace(destination / resource.name)
