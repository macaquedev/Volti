"""Build standalone PDF check executables or reuse the host runner's driver."""
import os
from pathlib import Path
import runpy
import subprocess
import sys

SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
SWIFT = ROOT / "Sources/Volti"
PDF_CHECKS = {
    "pdf-export": ("PDFExportChecks", ()),
    "pdf-assembly": ("PDFAssemblyChecks", ()),
    "pdf-layout": ("PDFLayoutChecks", ()),
    "bookmark-pdf": ("BookmarkPDFChecks", ("PDF/PDFExportSnapshots.swift", "PDF/PDFSource.swift")),
    "templates": ("TemplateChecks", ("Menus/Tools/TemplateFiles.swift",)),
}
COMMON_SOURCES = [
    *(f"PDF/PDF{name}.swift" for name in ("AnnotationWriter", "InkEdge", "ExportLayout",
                                         "File", "Lexer", "Object", "PageAssembly", "Security", "Update")),
    "Reader/PageNumbering.swift", "Reader/Annotation/AnnotationSpace.swift", "Import/Inflate.swift",
]


def compile_checks(binary, checks, entry=None):
    inputs = COMMON_SOURCES + [path for name in checks for path in PDF_CHECKS[name][1]]
    tests = [ROOT / "Tests" / f"{PDF_CHECKS[name][0]}.swift" for name in checks]
    batch_args = ["-D", "PDF_HOST_BATCH", entry] if entry else []
    subprocess.run([SCRIPTS / "swiftc-zlib", *(SWIFT / path for path in inputs),
                    *tests, *batch_args, "-o", binary], check=True)


def build(directory, name, driver=None):
    binary = directory.absolute() / name
    if driver is None:
        compile_checks(binary, [name])
    else:
        # Swift dispatches on its executable name. Keep fixture arguments unchanged.
        os.link(driver, binary)
    return binary


def build_driver(directory):
    entry = directory / "PDFHostDriver.swift"
    cases = "\n".join(f'        case "{name}": check = {test}.main'
                      for name, (test, _) in PDF_CHECKS.items())
    entry.write_text("""import Foundation

@main
enum PDFHostDriver {
    static func main() async throws {
        let check: () async throws -> Void
        switch URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent {
""" + cases + """
        default: throw CocoaError(.executableNotLoadable)
        }
        try await check()
    }
}
""", encoding="utf-8")
    driver = directory / "pdf-host"
    compile_checks(driver, PDF_CHECKS, entry)
    return driver


if __name__ == "__main__":
    # An internal route used only by check-host. Direct fixtures compile standalone.
    name, driver = sys.argv[1:]
    if name not in PDF_CHECKS:
        raise ValueError(f"Unknown PDF check {name!r}")
    runpy.run_path(str(SCRIPTS / f"check-{name}"))["main"](Path(driver))
