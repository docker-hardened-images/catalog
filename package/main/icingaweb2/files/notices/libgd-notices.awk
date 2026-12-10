# Prints every C comment block of the given files whose text names an author,
# a copyright, a license or a derivation, each headed by its file and line
# range and copied line for line. Run with LC_ALL=C over the sorted
# ext/gd/libgd/*.c and *.h of the PHP source gd.so is compiled from:
#   LC_ALL=C awk -f libgd-notices.awk $(LC_ALL=C ls ext/gd/libgd/*.[ch])
BEGIN {
  pat = "copyright|\\(c\\) [0-9]|permission|licen[cs]e|written by|derived from|borrowed|adapted from|author|based on"
}

FNR == 1 {
  incomment = 0
}

{
  rest = $0
  while (rest != "") {
    if (!incomment) {
      i = index(rest, "/*")
      if (i == 0) {
        break
      }
      incomment = 1
      start = FNR
      text = ""
      rest = substr(rest, i + 2)
    }
    j = index(rest, "*/")
    if (j == 0) {
      text = text rest "\n"
      break
    }
    text = text substr(rest, 1, j - 1)
    rest = substr(rest, j + 2)
    incomment = 0
    if (tolower(text) ~ pat) {
      blocks[++n] = FILENAME SUBSEP start SUBSEP FNR
    }
  }
  lines[FILENAME, FNR] = $0
}

END {
  for (b = 1; b <= n; b++) {
    split(blocks[b], f, SUBSEP)
    if (b > 1 && f[1] == prev[1] && f[2] <= prev[3]) {
      continue
    }
    printf "==> %s lines %d-%d <==\n", f[1], f[2], f[3]
    for (l = f[2]; l <= f[3]; l++) {
      print lines[f[1], l]
    }
    prev[1] = f[1]
    prev[3] = f[3]
  }
}
