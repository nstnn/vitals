import Foundation

/// The parent–child links between the processes of one scan.
///
/// A process whose parent is missing from the scan, or whose recorded parent started after it
/// (the parent exited and its pid was reused), is treated as a root. `launchd` lists pid 0,
/// `kernel_task`, as its parent; pid 0 is never treated as a parent, so both are roots.
public struct ProcessTree: Sendable {
    public let processes: [Int32: ProcessSample]
    private let parents: [Int32: Int32]
    private let children: [Int32: [Int32]]

    public init(_ samples: [ProcessSample]) {
        var processes: [Int32: ProcessSample] = [:]
        for sample in samples { processes[sample.pid] = sample }

        var parents: [Int32: Int32] = [:]
        var children: [Int32: [Int32]] = [:]
        for sample in processes.values {
            guard sample.parentPID != sample.pid, sample.parentPID != 0,
                  let parent = processes[sample.parentPID],
                  parent.startTime <= sample.startTime
            else { continue }
            parents[sample.pid] = parent.pid
            children[parent.pid, default: []].append(sample.pid)
        }
        self.processes = processes
        self.parents = parents
        self.children = children.mapValues { $0.sorted() }
    }

    public subscript(pid: Int32) -> ProcessSample? { processes[pid] }

    public func parent(of pid: Int32) -> ProcessSample? {
        parents[pid].flatMap { processes[$0] }
    }

    /// Direct children, sorted by pid.
    public func children(of pid: Int32) -> [ProcessSample] {
        (children[pid] ?? []).compactMap { processes[$0] }
    }

    /// The parent, its parent, and so on up to a root. Nearest first.
    public func ancestors(of pid: Int32) -> [ProcessSample] {
        var result: [ProcessSample] = []
        var visited: Set<Int32> = [pid]
        var current = pid
        while let next = parents[current], visited.insert(next).inserted, let process = processes[next] {
            result.append(process)
            current = next
        }
        return result
    }

    /// Every process below `pid`, parents before their children.
    public func descendants(of pid: Int32) -> [ProcessSample] {
        var result: [ProcessSample] = []
        var visited: Set<Int32> = [pid]
        var stack = (children[pid] ?? []).reversed() as [Int32]
        while let next = stack.popLast() {
            guard visited.insert(next).inserted, let process = processes[next] else { continue }
            result.append(process)
            stack.append(contentsOf: (children[next] ?? []).reversed())
        }
        return result
    }
}
