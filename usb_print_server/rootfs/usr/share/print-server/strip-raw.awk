# Removes the application/vnd.cups-raw rule and its continuation lines from mime.types.
/^application\/vnd\.cups-raw[ \t]/ { skip = 1 }
skip { if ($0 !~ /\\$/) skip = 0; next }
{ print }
