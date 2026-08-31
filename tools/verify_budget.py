#!/usr/bin/env python3
"""ตรวจสอบความถูกต้องของยอดงบประมาณโครงการ FNMS

ตรวจ 3 อย่าง:
  1. คอลัมน์ total ของแต่ละรายการ = ผลรวมของ fy2570 + fy2571 + fy2572
  2. ยอดรวมรายหมวดและยอดรวมทั้งโครงการตรงกับค่าที่ประกาศไว้ในเอกสาร
  3. ยอดรวมรายปีงบประมาณตรงกับค่าที่ประกาศไว้ในเอกสาร

ใช้: python3 tools/verify_budget.py
"""
import csv
import os
import sys
from collections import defaultdict

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CSV_PATH = os.path.join(BASE, "data", "budget.csv")

# ค่าที่ประกาศไว้ในเอกสาร docs/15-budget.md และ README.md
DECLARED_GRAND_TOTAL = 452_700_000
DECLARED_BY_YEAR = {
    "fy2570": 152_700_000,
    "fy2571": 186_000_000,
    "fy2572": 114_000_000,
}
DECLARED_BY_CATEGORY = {
    "1": 135_000_000,   # ค่าตอบแทนบุคลากร
    "2": 200_240_000,   # ค่าใช้สอย
    "3": 7_000_000,     # ค่าวัสดุ
    "4": 94_460_000,    # ค่าครุภัณฑ์
    "5": 16_000_000,    # ค่าใช้จ่ายอื่นๆ
}

YEARS = ("fy2570", "fy2571", "fy2572")


def thb(n):
    return f"{n:,}".rjust(15)


def main():
    errors = []
    by_year = defaultdict(int)
    by_cat = defaultdict(int)
    cat_names = {}
    grand = 0

    with open(CSV_PATH, encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            cat = row["category_no"]
            cat_names[cat] = row["category_name"]
            years = {y: int(row[y]) for y in YEARS}
            declared = int(row["total"])
            computed = sum(years.values())
            if declared != computed:
                errors.append(
                    f"รายการ {row['item_no']} ({row['item_name']}): "
                    f"total ระบุ {declared:,} แต่ผลรวมรายปี = {computed:,}"
                )
            for y, v in years.items():
                by_year[y] += v
            by_cat[cat] += computed
            grand += computed

    print("=" * 78)
    print("  ตรวจสอบยอดงบประมาณ — ระบบติดตาม แจ้งเตือน และบริหารจัดการชาวต่างชาติฯ (FNMS)")
    print("=" * 78)

    print("\nยอดรวมรายหมวด")
    print("-" * 78)
    for cat in sorted(by_cat, key=int):
        actual = by_cat[cat]
        want = DECLARED_BY_CATEGORY.get(cat)
        ok = "OK " if want == actual else "ผิด"
        if want != actual:
            errors.append(
                f"หมวด {cat} ({cat_names[cat]}): เอกสารระบุ {want:,} แต่คำนวณได้ {actual:,}"
            )
        print(f"  [{ok}] หมวด {cat} {cat_names[cat]:<24} {thb(actual)} บาท")

    print("\nยอดรวมรายปีงบประมาณ")
    print("-" * 78)
    for y in YEARS:
        actual = by_year[y]
        want = DECLARED_BY_YEAR[y]
        ok = "OK " if want == actual else "ผิด"
        if want != actual:
            errors.append(
                f"ปีงบประมาณ {y}: เอกสารระบุ {want:,} แต่คำนวณได้ {actual:,}"
            )
        print(f"  [{ok}] พ.ศ. 25{y[-2:]}                          {thb(actual)} บาท")

    print("\n" + "-" * 78)
    ok = "OK " if grand == DECLARED_GRAND_TOTAL else "ผิด"
    if grand != DECLARED_GRAND_TOTAL:
        errors.append(
            f"ยอดรวมทั้งโครงการ: เอกสารระบุ {DECLARED_GRAND_TOTAL:,} แต่คำนวณได้ {grand:,}"
        )
    print(f"  [{ok}] ยอดรวมทั้งโครงการ                   {thb(grand)} บาท")
    print("-" * 78)

    if errors:
        print("\nพบข้อผิดพลาด %d รายการ:" % len(errors))
        for e in errors:
            print("  - " + e)
        return 1

    print("\nยอดงบประมาณทุกระดับสอดคล้องกัน ผ่านการตรวจสอบทั้งหมด\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
