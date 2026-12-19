struct FunctionBodyScopes: Sendable {
    let scopes: [FunctionBodyScope]

    init(scopes: [FunctionBodyScope], excludedRanges: [Range<Int>] = []) {
        self.scopes = scopes
        let sorted = Self.sortedRegions(scopes: scopes, excludedRanges: excludedRanges)
        regions = sorted
        parentIndices = Self.parentIndices(for: sorted)
    }

    func isSchematizable(utf8Offset: Int) -> Bool {
        innermostScope(containing: utf8Offset) != nil
    }

    func innermostScope(containing utf8Offset: Int) -> FunctionBodyScope? {
        guard let region = innermostRegion(containing: utf8Offset) else { return nil }
        // An excluded region stops lookup so its offset cannot inherit an enclosing body.
        return region.scopeIndex.map { scopes[$0] }
    }

    // MARK: - Private

    private struct Region: Sendable {
        let range: Range<Int>
        let scopeIndex: Int?
    }

    private let regions: [Region]
    private let parentIndices: [Int?]

    private static func sortedRegions(
        scopes: [FunctionBodyScope], excludedRanges: [Range<Int>]
    ) -> [Region] {
        var regions = scopes.enumerated().map { index, scope in
            Region(range: scope.replacementRange, scopeIndex: index)
        }
        regions += excludedRanges.map { Region(range: $0, scopeIndex: nil) }
        regions.sort { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound < rhs.range.lowerBound
            }
            return lhs.range.upperBound > rhs.range.upperBound
        }
        return regions
    }

    private static func parentIndices(for regions: [Region]) -> [Int?] {
        var parents: [Int?] = []
        parents.reserveCapacity(regions.count)
        var open: [Int] = []
        for (index, region) in regions.enumerated() {
            while let last = open.last, regions[last].range.upperBound <= region.range.lowerBound {
                open.removeLast()
            }
            parents.append(open.last)
            open.append(index)
        }
        return parents
    }

    private func innermostRegion(containing utf8Offset: Int) -> Region? {
        var candidate = lastRegionIndex(startingAtOrBefore: utf8Offset)
        while let index = candidate {
            let region = regions[index]
            if utf8Offset < region.range.upperBound {
                return region
            }
            candidate = parentIndices[index]
        }
        return nil
    }

    private func lastRegionIndex(startingAtOrBefore utf8Offset: Int) -> Int? {
        var low = 0
        var high = regions.count
        while low < high {
            let middle = (low + high) / 2
            if regions[middle].range.lowerBound <= utf8Offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? low - 1 : nil
    }
}
