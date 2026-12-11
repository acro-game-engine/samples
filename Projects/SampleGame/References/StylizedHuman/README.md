# Stylized Human reference silhouettes

`front.png` (seen from -Z) and `right.png` (seen from +X) are filled, straight-on silhouettes on a
transparent background, used to fit the Mesh Builder's Stylized Human example with
`meshBuild.compare`:

```json
{"path": "Models/Human.meshbuild",
 "references": {"front": "References/StylizedHuman/front.png", "right": "References/StylizedHuman/right.png"},
 "referenceSize": {"height": 1.765}}
```

**Source and license:** drawn for this project by `Scripts/make-human-reference.py` (no third-party
images), so they are covered by the repository's license. A short search found no CC0 / public
domain front + side turnaround of one stylized figure with the arms clear of the body (the CC0
silhouettes found were single front views of realistic figures), so the script draws them from a
stylized proportion chart instead: 1.765 m to the top of the hair, about 6.5 heads (the classic
8-head academic figure, as in Andrew Loomis's *Figure Drawing for All It's Worth*, 1943, made
stylized with fewer, larger heads), eyes on the head's middle line, the crotch near half the
height, the arms in an A-pose (upper arm 40 degrees out from vertical, forearm 35). The numbers
are in the script; run it again to change them.
