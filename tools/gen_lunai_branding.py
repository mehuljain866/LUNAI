#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate Android VectorDrawables from the user-supplied LUNAI SVG artwork."""
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
ANDROID_NS = "http://schemas.android.com/apk/res/android"
ET.register_namespace("android", ANDROID_NS)


def attr(name, value):
    return f"{{{ANDROID_NS}}}{name}", value


def generate(svg_name, out_name, width_dp, height_dp, monochrome=False, scale=1.0):
    source = ROOT / "assets" / svg_name
    svg = ET.parse(source).getroot()
    _, _, width, height = svg.attrib["viewBox"].split()
    width, height = float(width), float(height)
    vector = ET.Element("vector", {
        attr("width", f"{width_dp}dp")[0]: f"{width_dp}dp",
        attr("height", f"{height_dp}dp")[0]: f"{height_dp}dp",
        attr("viewportWidth", str(width))[0]: str(width),
        attr("viewportHeight", str(height))[0]: str(height),
    })
    drawing = vector
    if scale != 1.0:
        drawing = ET.SubElement(vector, "group", {
            attr("pivotX", str(width / 2))[0]: str(width / 2),
            attr("pivotY", str(height / 2))[0]: str(height / 2),
            attr("scaleX", str(scale))[0]: str(scale),
            attr("scaleY", str(scale))[0]: str(scale),
        })
    for node in svg:
        tag = node.tag.rsplit("}", 1)[-1]
        if tag == "rect":
            d = f"M0,0 H{width:g} V{height:g} H0Z"
            fill = node.attrib.get("fill", "#FFFFFF")
            ET.SubElement(drawing, "path", {
                attr("fillColor", fill)[0]: fill,
                attr("pathData", d)[0]: d,
            })
        elif tag == "path":
            fill = "#FFFFFFFF" if monochrome else node.attrib.get("fill", "#1E1E1E")
            ET.SubElement(drawing, "path", {
                attr("fillColor", fill)[0]: fill,
                attr("fillType", "evenOdd")[0]: "evenOdd",
                attr("pathData", node.attrib["d"])[0]: node.attrib["d"],
            })
    out = ROOT / "app" / "res" / "drawable" / out_name
    ET.indent(vector, space="    ")
    out.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        + ET.tostring(vector, encoding="unicode") + "\n",
        encoding="utf-8",
    )
    print(out.relative_to(ROOT))


def main():
    # Adaptive icons reserve a substantial safe zone for the launcher's mask.
    generate("lunai-app-icon.svg", "ic_launcher_foreground.xml", 108, 108, scale=0.72)
    generate("lunai-app-icon.svg", "ic_launcher_monochrome.xml", 108, 108,
             monochrome=True, scale=0.72)
    # The system startup emblem uses the full mark; the boot screen uses the wordmark.
    generate("lunai-app-icon.svg", "lunai_splash_emblem.xml", 224, 224)
    generate("lunai-wordmark.svg", "lunai_wordmark.xml", 224, 224)
    generate("lunai-wordmark-text.svg", "lunai_wordmark_text.xml", 400, 107.5)


if __name__ == "__main__":
    main()
