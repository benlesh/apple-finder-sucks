// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import StateMachine

/// Every machine in the app and its installer, for the graphs and the tests. Add new ones here.
public enum AllMachines {
    public static var graphs: [MachineGraph] {
        [FolderMachine.machine.graph, SearchMachine.machine.graph, NameMachine.machine.graph, PathMachine.machine.graph, JobMachine.machine.graph, ArchiveMachine.machine.graph,
         TabDragMachine.machine.graph, PanelMachine.machine.graph, SortOptionsMachine.machine.graph, NoticeMachine.machine.graph, PlayerMachine.machine.graph, UpdateMachine.machine.graph, InstallerMachine.machine.graph, GitMachine.machine.graph,
         GitMenuMachine.machine.graph, GitActionMachine.machine.graph, GitCommitMachine.machine.graph, GitPanelMachine.machine.graph, GitHistoryMachine.machine.graph, SpaceMachine.machine.graph]
    }
}
