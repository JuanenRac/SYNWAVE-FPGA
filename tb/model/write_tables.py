# =============================================================================
# SYNWAVE - tb/model/write_tables.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Writes the ROM contents of rtl/ from the host models."""
from pathlib import Path

import dab_model
import fm_model

ROOT = Path(__file__).resolve().parent.parent.parent

for name, make in {**fm_model.TABLES, **dab_model.TABLES}.items():
    (ROOT / name).write_bytes(make().encode("ascii"))
    print(name)
