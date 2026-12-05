import re, glob, json
INT_EXPR = {"days", "added", "Int(status)", "request.others.count", "downloads.activeCount",
           "store.identities.count", "store.softwareIdentities.count", "store.trustAnchors.count",
           "ProLimit.clientCertificates.freeAllowance", "ProLimit.trustAnchors.freeAllowance", "$0"}
pat = re.compile(r'(Text\(verbatim:\s*)?(?:\b(?:Text|CommandMenu|Button|Label|Toggle|TextField|SecureField|Section|LabeledContent|navigationTitle|Picker|ContentUnavailableView|confirmationDialog|LocalizedStringKey)\(\s*"((?:[^"\\]|\\.)*)"|String\(localized:\s*"((?:[^"\\]|\\.)*)")')

def convert(s):
    out, i = "", 0
    while i < len(s):
        if s.startswith("\\(", i):
            depth, j = 1, i + 2
            while depth:
                if s[j] == "(": depth += 1
                elif s[j] == ")": depth -= 1
                j += 1
            expr = s[i+2:j-1]
            out += "%lld" if expr in INT_EXPR else "%@"
            i = j
        else:
            out += s[i]; i += 1
    return out

def extract():
    keys = set()
    for f in glob.glob("App/Sources/**/*.swift", recursive=True):
        src = open(f).read()
        for m in pat.finditer(src):
            if m.group(1): continue
            s = m.group(2) if m.group(2) is not None else m.group(3)
            # a string literal may contain parens inside interpolation which the regex handled via [^"\\]|\\.
            keys.add(convert(s))
    return keys

if __name__ == "__main__":
    for k in sorted(extract()):
        if "%" in k: print(repr(k))
