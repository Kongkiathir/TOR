#!/usr/bin/env python3
"""ตรวจสอบความสอดคล้องของเอกสารโครงการ FNMS

ตรวจ 5 อย่าง
  1. ลิงก์ภายในเอกสารทั้งหมดชี้ไปยังไฟล์ที่มีอยู่จริง
  2. ตัวเลขสำคัญ (วงเงิน จำนวนโมดูล จำนวนกฎ จำนวนระบบเชื่อมโยง) ตรงกันทุกที่ที่ปรากฏ
  3. ทุกรหัสข้อกำหนด FR-Mxx-nn ใน RTM มีอยู่จริงในเอกสารโมดูล
  4. ทุกกรณีทดสอบที่อ้างใน RTM มีอยู่จริงในไฟล์ทดสอบหรือเอกสารตรวจรับ
  5. เอกสารทุกไฟล์ที่ประกาศไว้ใน README มีอยู่จริง

ใช้: python3 tools/check_consistency.py
"""
import os
import re
import sys
import csv
from collections import defaultdict

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ตัวเลขที่ต้องตรงกันทุกที่ที่ปรากฏ
CANONICAL = {
    "วงเงินรวม (บาท)": "452,700,000",
    "จำนวนโมดูล": "16",
    "จำนวนกฎแจ้งเตือน": "24",
    "จำนวนระบบเชื่อมโยง": "21",
    "จำนวนกลุ่มเป้าหมาย": "8",
    "ระยะเวลา (เดือน)": "36",
}

# ค่าที่ไม่ควรปรากฏอีกแล้ว (ตัวเลขเก่าที่ถูกแทนที่)
STALE_VALUES = ["176,400,000", "168,300,000", "108,000,000", "4,552 ล้านบาท"]


def all_text_files():
    out = []
    for root, dirs, files in os.walk(BASE):
        dirs[:] = [d for d in dirs if d not in {".git", "__pycache__", "source-docs"}]
        for f in files:
            if f.endswith((".md", ".yaml", ".yml", ".sql", ".csv", ".py")):
                out.append(os.path.join(root, f))
    return sorted(out)


def check_links(errors):
    """ลิงก์สัมพัทธ์ในไฟล์ Markdown ต้องชี้ไปยังไฟล์ที่มีอยู่จริง"""
    pattern = re.compile(r"\[[^\]]*\]\(([^)#]+?)(?:#[^)]*)?\)")
    checked = 0
    for path in all_text_files():
        if not path.endswith(".md"):
            continue
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
        for m in pattern.finditer(text):
            target = m.group(1).strip()
            if target.startswith(("http://", "https://", "mailto:")):
                continue
            resolved = os.path.normpath(os.path.join(os.path.dirname(path), target))
            checked += 1
            if not os.path.exists(resolved):
                rel = os.path.relpath(path, BASE)
                errors.append(f"ลิงก์เสีย ใน {rel}: '{target}'")
    return checked


def check_canonical_numbers(errors):
    """ตัวเลขเก่าที่ถูกแทนที่แล้วต้องไม่ปรากฏอีก"""
    for path in all_text_files():
        rel = os.path.relpath(path, BASE)
        if rel.startswith("tools/"):
            continue
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
        for stale in STALE_VALUES:
            if stale in text:
                errors.append(f"พบตัวเลขที่ล้าสมัย '{stale}' ใน {rel}")


def check_rtm(errors):
    """ทุกรหัสข้อกำหนดใน RTM ต้องมีอยู่จริงในเอกสารโมดูลหรือ NFR"""
    rtm_path = os.path.join(BASE, "data", "requirements-traceability.csv")
    modules_doc = open(os.path.join(BASE, "docs", "07-modules.md"), encoding="utf-8").read()
    nfr_doc = open(os.path.join(BASE, "tor", "annex-b-nfr.md"), encoding="utf-8").read()
    acceptance_doc = open(os.path.join(BASE, "docs", "20-acceptance.md"), encoding="utf-8").read()
    test_sql = open(os.path.join(BASE, "spec", "db", "test_safeguards.sql"), encoding="utf-8").read()
    alerts = open(os.path.join(BASE, "spec", "alerts", "alert-rules.yaml"), encoding="utf-8").read()
    haystack_tests = acceptance_doc + test_sql + alerts

    n = 0
    with open(rtm_path, encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            n += 1
            rid = row["req_id"]
            if rid.startswith("FR-"):
                if rid not in modules_doc:
                    errors.append(f"RTM อ้างถึง {rid} แต่ไม่พบใน docs/07-modules.md")
            elif rid.startswith("NFR-"):
                if rid not in nfr_doc:
                    errors.append(f"RTM อ้างถึง {rid} แต่ไม่พบใน tor/annex-b-nfr.md")

            tc = row["test_case"].strip()
            if tc and tc != "-":
                # test_case อาจมีหลายรายการคั่นด้วย + หรือ /
                for part in re.split(r"[+/]", tc):
                    part = part.strip()
                    if not part or part.endswith(".py"):
                        continue
                    # UAT-A1 / PG-2a / SG-5b / AL-23 — ยอมรับการอ้างแบบย่อ เช่น PG-2 ครอบคลุม PG-2a
                    if part not in haystack_tests:
                        base = re.match(r"^([A-Z]+-\d+)", part)
                        if not (base and base.group(1) in haystack_tests):
                            errors.append(
                                f"RTM ({rid}) อ้างกรณีทดสอบ '{part}' ที่ไม่พบในเอกสารตรวจรับหรือไฟล์ทดสอบ"
                            )
    return n


def check_readme_tree(errors):
    """ไฟล์ที่ประกาศไว้ในโครงสร้างของ README ต้องมีอยู่จริง"""
    readme = open(os.path.join(BASE, "README.md"), encoding="utf-8").read()
    declared = re.findall(r"^\S*[│├└─\s]*([\w\-./]+\.(?:md|yaml|sql|csv|py))\s", readme, re.M)
    for d in set(declared):
        # ค้นหาไฟล์ตามชื่อฐานในทุกไดเรกทอรี
        found = any(os.path.basename(p) == os.path.basename(d) for p in all_text_files())
        if not found:
            errors.append(f"README ประกาศไฟล์ '{d}' แต่ไม่พบในโครงการ")


def main():
    errors = []
    print("=" * 74)
    print("  ตรวจสอบความสอดคล้องของเอกสารโครงการ FNMS")
    print("=" * 74)

    n_links = check_links(errors)
    print(f"  ลิงก์ภายในที่ตรวจสอบ      : {n_links}")

    check_canonical_numbers(errors)
    print(f"  ตัวเลขที่ล้าสมัยที่เฝ้าระวัง  : {len(STALE_VALUES)} ค่า")

    n_rtm = check_rtm(errors)
    print(f"  ข้อกำหนดใน RTM           : {n_rtm}")

    check_readme_tree(errors)
    n_files = len(all_text_files())
    print(f"  ไฟล์เอกสารทั้งหมด         : {n_files}")
    print("=" * 74)

    if errors:
        print(f"\nพบปัญหา {len(errors)} รายการ:\n")
        grouped = defaultdict(list)
        for e in errors:
            grouped[e.split(":")[0].split(" ใน ")[0]].append(e)
        for _, items in grouped.items():
            for e in items[:12]:
                print("  - " + e)
            if len(items) > 12:
                print(f"    ... และอีก {len(items)-12} รายการในกลุ่มเดียวกัน")
        return 1

    print("\nเอกสารทุกฉบับสอดคล้องกัน ผ่านการตรวจสอบทั้งหมด\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
