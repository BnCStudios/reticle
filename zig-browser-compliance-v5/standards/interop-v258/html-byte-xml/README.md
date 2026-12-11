# HTML encoding compatibility without parsing an XML document

The native bounded HTML prescan can recognize the legacy XML-shaped single-byte label and BOMless UTF-16 signatures, with UTF-8 BOM, transport and HTML-meta handling retaining their distinct provenance. The existing 1,024-byte window is unchanged. The charset phase moves from 36/87 to 81/87 exact frozen Chromium child cases with no regressions; late-byte and unsupported replacement cases remain held.

A second distinct boundary is needed after bytes are decoded. The strict static HTML projection now recognizes a single inert, closed XML-shaped leading bogus comment before an exact standards HTML doctype; it must see the true first terminator, and never derives mode from an XML hint. Old normal doctype and parser guards stay in place. In six actual CLI HTTP controls Chromium and Zig select the same charset, and the native rendered action name still matches. No XML document rendering or other navigation is activated.
