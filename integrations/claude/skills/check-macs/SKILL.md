---
name: check-macs
description: Check the health of the user's Macs with MacPeek and say which need attention. Use for "check my Macs", "is anything wrong with my Macs?" or "which Mac is slow?".
---
# Check the Macs

1. Call `fleet_overview` for CPU, memory and uptime of every Mac this assistant may reach. If the user named one Mac, look at that one only.
2. For each Mac that answered, call `alerts` and `disks`. With more than 10 Macs, do this only for those that stand out, and say so.
3. For a Mac with high CPU or memory pressure, call `processes_list` (limit 10) to name the cause.

Answer with the Macs that need attention first: the Mac, what is wrong with its figure, and the next step. Then one line for the healthy ones. Name every Mac that could not be reached; never count it as healthy.

This only reads. Do not quit, stop or clean anything unless the user asks.

If the MacPeek tools are missing or say they are not connected, use the `connect` skill.
