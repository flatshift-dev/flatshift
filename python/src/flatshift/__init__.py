import sys

__version__ = "0.0.1"

MESSAGE = """flatshift is coming soon.
  https://flatshift.dev
  https://github.com/flatshift-dev/flatshift"""


def main() -> None:
    if sys.argv[1:2] in (["--version"], ["-V"]):
        print(f"flatshift {__version__}")
    else:
        print(MESSAGE)
