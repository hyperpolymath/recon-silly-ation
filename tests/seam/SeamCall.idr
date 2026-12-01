-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| R-9h: a program that calls every binding in Abi.Foreign through the
||| built library. tests/seam_call.sh compiles it with the Chez backend
||| (shared library) and with RefC (static library and C header) and runs
||| it. It prints one line per check and exits 1 if any check fails.
module SeamCall

import Abi.Types
import Abi.Foreign
import Data.List
import System

check : String -> Bool -> IO Bool
check name ok = do
  putStrLn ((if ok then "ok   " else "FAIL ") ++ name)
  pure ok

isPrefix : String -> String -> Bool
isPrefix p s = isPrefixOf (unpack p) (unpack s)

contains : String -> String -> Bool
contains needle hay = isInfixOf (unpack needle) (unpack hay)

main : IO ()
main = do
  v <- version
  b <- buildInfo
  c1 <- check "version is 0.1.0" (v == "0.1.0")
  c2 <- check "build_info names the library" (isPrefix "recon_silly_ation built with Zig" b)
  Just h <- init
    | Nothing => do _ <- check "init returns a handle" False
                    exitWith (ExitFailure 1)
  c3 <- check "init returns a handle" True
  ini <- isInitialized h
  c4 <- check "handle is initialised" ini
  r <- process h 42
  c5 <- check "process returns Ok" (either (const False) (const True) r)
  e0 <- lastError
  c6 <- check "no error after success" (e0 == Nothing)
  free h
  let bundle = "{\"schema\":\"reconcile-input/v0\",\"repo\":\"o/r\",\"rev\":\"r1\",\"files\":[\"a.md\"],\"docs\":[]}"
  ok <- reconcile bundle Nothing 7
  c7 <- check "reconcile returns findings/v0" (either (const False) (contains "\"findings/v0\"") ok)
  ok2 <- reconcile bundle (Just bundle) 7
  c8 <- check "reconcile with a base returns findings/v0" (either (const False) (contains "\"findings/v0\"") ok2)
  bad <- reconcile "{}" Nothing 0
  wrong <- reconcile "{\"schema\":\"x\",\"repo\":\"o/r\",\"rev\":\"r\",\"files\":[],\"docs\":[]}" Nothing 0
  c10 <- check "wrong schema gives Left with the schema message" (wrong == Left "Input is not reconcile-input/v0 with docmodel/v0 docs")
  c9 <- check "bad input gives Left with the library's message" (bad == Left "Input is not valid JSON for reconcile-input/v0")
  if all id [c1, c2, c3, c4, c5, c6, c7, c8, c9, c10]
    then putStrLn "SEAM: PASS"
    else do putStrLn "SEAM: FAIL"
            exitWith (ExitFailure 1)
