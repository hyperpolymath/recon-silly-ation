-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Watched to fail (R-5 a): the reverse edge, from authorship into a
||| per-file credit slot, must not typecheck either: propagation narrows
||| both ends of a constraint.
module BackEdge

import Data.So
import Recon.Graph

bad : GEdge
bad = MkGEdge (MkNode "authorship" (MkCls Authorship RepoWide))
              (MkNode "credit:README.adoc" (MkCls Credit PerFile)) Exists Oh
