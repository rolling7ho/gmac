//
//  SteamLauncher+AutoBackend.swift
//  GmacKit
//
//  This file is part of Gmac, a fork of Whisky.
//
//  Gmac is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Gmac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Gmac.
//  If not, see https://www.gnu.org/licenses/.
//

import Foundation

public extension SteamLauncher {
    /// Resolves an automatic backend from the PE import tables of `executables`
    /// when the bottle is on `.recommended` and `overrides.graphicsBackend` is unset.
    @MainActor
    static func automaticBackend(
        for overrides: ProgramOverrides,
        executables: [URL],
        bottle: Bottle,
        d3dMetalAvailable: Bool = GPTKImporter.isDeployed(),
        dxmtAvailable: Bool = GmacWineInstaller.isBackendAvailable(.dxmt)
    ) -> ProgramOverrides {
        var resolved = overrides
        guard resolved.graphicsBackend == nil, bottle.settings.graphicsBackend == .recommended else {
            return resolved
        }
        guard let api = GraphicsAPIDetector.detect(executables: executables),
              let backend = GraphicsAPIDetector.backend(
                  for: api,
                  d3dMetalAvailable: d3dMetalAvailable,
                  dxmtAvailable: dxmtAvailable
              )
        else {
            return resolved
        }
        resolved.graphicsBackend = backend
        return resolved
    }
}

extension SteamLauncher {
    /// The plan's overrides, with a translation layer picked for the game's
    /// graphics API when the bottle is on Automatic and nothing chose one.
    ///
    /// Like CrossOver's Auto: a DirectX 12 game gets D3DMetal, a DirectX 9,
    /// OpenGL or Vulkan one Wine's own renderer, and DirectX 11 DXMT when
    /// D3DMetal is absent and native DXMT is installed (otherwise the bottle's
    /// recommended layer).
    @MainActor
    static func automaticBackend(
        for plan: LaunchPlan,
        installURL: URL?,
        bottle: Bottle,
        d3dMetalAvailable: Bool = GPTKImporter.isDeployed(),
        dxmtAvailable: Bool = GmacWineInstaller.isBackendAvailable(.dxmt)
    ) -> ProgramOverrides {
        let overrides = plan.overrides
        guard overrides.graphicsBackend == nil, bottle.settings.graphicsBackend == .recommended,
              let installURL
        else { return overrides }
        let listed = Set(plan.gameExecutables.map { $0.lowercased() })
        let all = SteamLibrary.executableURLs(under: installURL)
        let scanned = listed.isEmpty ? all : all.filter { listed.contains($0.lastPathComponent.lowercased()) }
        return automaticBackend(
            for: overrides,
            executables: scanned.isEmpty ? all : scanned,
            bottle: bottle,
            d3dMetalAvailable: d3dMetalAvailable,
            dxmtAvailable: dxmtAvailable
        )
    }
}
