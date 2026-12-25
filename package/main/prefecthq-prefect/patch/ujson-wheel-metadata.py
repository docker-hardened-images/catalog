"""Extend the pinned Prefect 2 wheel's ujson range without changing its code."""

import base64
import csv
import hashlib
import io
import sys
from zipfile import ZipFile


def record_fields(data):
    digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=")
    return ["sha256=" + digest.decode("ascii"), str(len(data))]


def patch_wheel(source, output, version):
    dist_info = f"prefect-{version}.dist-info"
    metadata_path = f"{dist_info}/METADATA"
    record_path = f"{dist_info}/RECORD"
    old_requirement = b"Requires-Dist: ujson<6.0.0,>=5.8.0"
    new_requirement = b"Requires-Dist: ujson<=6.0.0,>=5.8.0"

    with ZipFile(source) as wheel:
        names = wheel.namelist()
        if len(set(names)) != len(names) or any(
            record_path + suffix in names for suffix in (".jws", ".p7s")
        ):
            raise SystemExit("Cannot repack a signed wheel or one with duplicate members")
        metadata = wheel.read(metadata_path)
        headers, separator, body = metadata.partition(b"\n\n")
        lines = headers.split(b"\n")
        if not separator or lines.count(old_requirement) != 1:
            raise SystemExit("Expected Prefect's original ujson requirement exactly once")
        lines[lines.index(old_requirement)] = new_requirement
        patched = b"\n".join(lines) + separator + body

        rows = list(csv.reader(io.StringIO(wheel.read(record_path).decode("utf-8"), newline="")))
        matching = [row for row in rows if row and row[0] == metadata_path]
        if matching != [[metadata_path, *record_fields(metadata)]]:
            raise SystemExit("Wheel RECORD does not match the original METADATA")
        matching[0][1:] = record_fields(patched)
        record = io.StringIO(newline="")
        csv.writer(record, lineterminator="\n").writerows(rows)

        replacements = {metadata_path: patched, record_path: record.getvalue().encode("utf-8")}
        with ZipFile(output, "w") as result:
            for entry in wheel.infolist():
                data = replacements[entry.filename] if entry.filename in replacements else wheel.read(entry)
                result.writestr(entry, data)


if __name__ == "__main__":
    patch_wheel(*sys.argv[1:])
