import Foundation
let drives = Bridge.drives("8: 1540 or 1541 (XP1541)\n9: 1571\nerror: test\n")
precondition(drives.map(\.id) == [8,9]); precondition(Bridge.drives("").isEmpty); precondition(Bridge.drives("99: invalid").isEmpty); print("3 parser cases passed")
