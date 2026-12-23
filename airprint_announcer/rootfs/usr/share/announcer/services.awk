# Turns the printer list of "ipptool -tv" into Avahi service files, one per printer, in DIR.
# The records are those that CUPS itself announces for AirPrint.
function xml(s) {
    gsub(/[[:cntrl:]]/, " ", s)
    gsub(/&/, "\\&amp;", s)
    gsub(/</, "\\&lt;", s)
    gsub(/>/, "\\&gt;", s)
    return s
}
function txt(key, content) {
    if (content != "") print "    <txt-record>" xml(substr(key "=" content, 1, 250)) "</txt-record>" > file
}
function finish(    queue, label, formats, wanted, n, i, pdl, color, duplex) {
    queue = value["printer-name"]
    if (queue !~ /^[A-Za-z0-9_-]+$/) { split("", value); return }
    label = value["printer-info"] == "" ? queue : value["printer-info"]
    if (label in used) label = label " (" queue ")"
    used[label] = 1
    formats = "," value["document-format-supported"] ","
    n = split("application/pdf image/urf image/jpeg image/png image/pwg-raster", wanted, " ")
    for (i = 1; i <= n; i++) if (index(formats, "," wanted[i] ",")) pdl = pdl (pdl == "" ? "" : ",") wanted[i]
    color = value["color-supported"] == "true" ? "T" : "F"
    duplex = value["sides-supported"] ~ /two-sided/ ? "T" : "F"
    sub(/^urn:uuid:/, "", value["printer-uuid"])

    file = DIR "/" queue ".service"
    print "<?xml version=\"1.0\" encoding=\"utf-8\"?>" > file
    print "<!DOCTYPE service-group SYSTEM \"avahi-service.dtd\">" > file
    print "<service-group>" > file
    print "  <name>" xml(substr(label, 1, 60)) "</name>" > file
    print "  <service protocol=\"ipv4\">" > file
    print "    <type>_ipp._tcp</type>" > file
    print "    <subtype>_universal._sub._ipp._tcp</subtype>" > file
    print "    <subtype>_print._sub._ipp._tcp</subtype>" > file
    print "    <port>" PORT "</port>" > file
    txt("txtvers", "1")
    txt("qtotal", "1")
    txt("rp", "printers/" queue)
    txt("ty", value["printer-make-and-model"])
    txt("note", value["printer-location"])
    txt("product", "(" label ")")
    txt("pdl", pdl)
    txt("URF", value["urf-supported"])
    txt("UUID", value["printer-uuid"])
    txt("Color", color)
    txt("Duplex", duplex)
    txt("Copies", "T")
    txt("priority", "0")
    print "  </service>" > file
    print "</service-group>" > file
    close(file)
    split("", value)
}
/^ *-- separator --/ { finish(); next }
match($0, /^ +[a-z-]+ \([^)]*\) = /) {
    key = $1
    content = substr($0, RSTART + RLENGTH)
    if (key in value) finish()   # next printer
    value[key] = content
}
END { finish() }
