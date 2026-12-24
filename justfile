# Check staged content and tracked working files independently.
check-privacy:
    nix shell -f scripts/privacy-tools.nix -c python3 -I scripts/check-privacy.py

# Check every outgoing commit and tree. Pass "full" for all ancestors of HEAD.
check-publish base="origin/master":
    nix shell -f scripts/privacy-tools.nix -c python3 -I scripts/check-privacy.py --publish {{quote(base)}}

test-privacy:
    nix shell -f scripts/privacy-tools.nix -c python3 -I tests/privacy.py
