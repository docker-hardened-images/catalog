# Match each complete permission grant in its own source notice.
BEGIN {
  grant = "** Permission to use, copy, modify, and distribute this software and its\n"
  grant = grant "** documentation for any purpose and without fee is hereby granted, provided\n"
  grant = grant "** that the above copyright notice appear in all copies and that both that\n"
  grant = grant "** copyright notice and this permission notice appear in supporting\n"
  grant = grant "** documentation.  This software is provided \"as is\" without express or\n"
  grant = grant "** implied warranty.\n"
  gif_grant = "\n** Copyright (C) 1989 by Jef Poskanzer.\n**\n" grant
  wbmp_grant = "   " grant
  gsub(/\n\*\*/, "\n   **", wbmp_grant)
}

/^\/\* Code drawn from ppmtogif\.c,/ {
  in_gif = 1
  block = ""
}

in_gif {
  end = index($0, "*/")
  if (end) {
    if (index(block substr($0, 1, end - 1), gif_grant)) {
      gif_found = 1
    }
    in_gif = 0
  } else {
    block = block $0 "\n"
  }
}

/^   WBMP: Wireless Bitmap / {
  in_wbmp = 1
  wbmp = ""
}

in_wbmp {
  if (index($0, "*/")) {
    maurice = index(wbmp, "Copyright (C) Maurice Szmurlo")
    terje = index(wbmp, "Terje Sannum")
    wbmp_found = maurice && terje > maurice &&
      index(substr(wbmp, maurice, terje - maurice), wbmp_grant) &&
      index(substr(wbmp, terje), wbmp_grant)
    in_wbmp = 0
  } else {
    wbmp = wbmp $0 "\n"
  }
}

/^ \* Copyright \(c\) 1997-1998 Sun Microsystems, Inc\.$/ { tcl_found = 1 }
/^ \* Copyright \(C\) 1991-1996, Thomas G\. Lane\.$/ { ijg_found = 1 }
/^This software is based in part on the work of the Independent JPEG Group\.$/ { ijg_ack_found = 1 }

END {
  if (!gif_found) print "missing or incomplete GIF encoder permission notice" > "/dev/stderr"
  if (!wbmp_found) print "missing or incomplete WBMP permission notices" > "/dev/stderr"
  if (!tcl_found) print "missing Tcl source attribution" > "/dev/stderr"
  if (!ijg_found || !ijg_ack_found) print "missing IJG source attribution or acknowledgment" > "/dev/stderr"
  exit !(gif_found && wbmp_found && tcl_found && ijg_found && ijg_ack_found)
}
