// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import StateMachine

/// Every machine in the app, for the graphs and the tests. Add new ones here.
public enum AllMachines {
    public static var graphs: [MachineGraph] {
        [FolderMachine.machine.graph, PageMachine.machine.graph, SearchMachine.machine.graph, NameMachine.machine.graph, PathMachine.machine.graph, JobMachine.machine.graph,
         TabDragMachine.machine.graph, PanelMachine.machine.graph, SortOptionsMachine.machine.graph, NoticeMachine.machine.graph, PlayerMachine.machine.graph]
    }
}
