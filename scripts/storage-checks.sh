# Sourced from the repository root by check-collections and check-rescan.
# Each caller adds its fixtures and main.swift to src before publication.
stage_storage_checks() {
    if [[ ! -d .build/checkouts/GRDB.swift ]]; then swift package resolve; fi
    host=$1
    stage=$(mktemp -d "$host.XXXXXXXX")
    trap 'rm -rf "$stage"' EXIT
    src="$stage/Sources/Checks"
    mkdir -p "$src"
    cat > "$stage/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "$2",
    dependencies: [.package(path: "../checkouts/GRDB.swift")],
    targets: [.executableTarget(name: "Checks", dependencies: [.product(name: "GRDB", package: "GRDB.swift")])]
)
SWIFT
    cp Sources/Volti/Collections/{Setlist,CollectionsMigrations,CollectionsStore}.swift "$src/"
    cp Sources/Volti/{Storage/Score,Library/SortKey,Settings/MIDICommand,Usage/UsageStore,PDF/PDFExportMigrations}.swift "$src/"
    local reader=Sources/Volti/Reader
    cp "$reader"/{PageNumbering,ReaderMigrations,PageSaver,ReaderStorage,CropBackup,PageCrop,CropGeometry,PageSize,PageLink}.swift "$src/"
    cp "$reader"/Annotation/{AnnotationRecords,AnnotationCopy,AnnotationSpace,AnnotationRotation}.swift "$src/"
    # Omit only the UI library lookup from the persisted button model.
    sed '/^extension LibraryModel {/,$d' "$reader/PageButton.swift" > "$src/PageButton.swift"
}

run_storage_checks() {
    python3 scripts/sync-check-inputs "$stage" "$host"
    swift run --package-path "$host" -j 4 "$@"
}
