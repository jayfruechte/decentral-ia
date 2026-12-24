import re


def normalize(name):
    name = re.sub(r"[^a-z0-9 ]", "", name.lower()).strip()
    return re.sub(
        r" (avenue|ave|boulevard|blvd|street|st|drive|dr|road|rd|lane|ln|way|parkway|pkwy|place|pl|court|ct|trail|tr)$",
        "",
        name,
    )
