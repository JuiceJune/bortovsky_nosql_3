"""Convert MovieLens 1M .dat files (`::`-separated, Latin-1) to UTF-8 CSV for Neo4j LOAD CSV.

Run once from the project root:  python convert.py
Output goes to import/, which docker-compose mounts into the Neo4j container.
"""
import csv
from pathlib import Path

ROOT = Path(__file__).parent
OUT = ROOT / "import"

# (source file, output file, header, how many leading fields to keep)
FILES = [
    ("movies.dat", "movies.csv", ["movieId", "title", "genres"], 3),
    ("ratings.dat", "ratings.csv", ["userId", "movieId", "rating", "timestamp"], 4),
    ("users.dat", "users.csv", ["userId", "gender", "age", "occupation"], 4),  # zip dropped
]


def convert(src: str, dst: str, header: list[str], keep: int) -> int:
    rows = 0
    with open(ROOT / src, encoding="latin-1") as f_in, \
         open(OUT / dst, "w", newline="", encoding="utf-8") as f_out:
        writer = csv.writer(f_out)
        writer.writerow(header)
        for line in f_in:
            line = line.rstrip("\r\n")
            if not line:
                continue
            writer.writerow(line.split("::")[:keep])
            rows += 1
    return rows


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    for src, dst, header, keep in FILES:
        n = convert(src, dst, header, keep)
        print(f"{src:12} -> import/{dst:12} {n:>9,} rows")
