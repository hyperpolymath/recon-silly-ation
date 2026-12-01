-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Foreign Function Interface Bridge
|||
||| Raw FFI calls into librecon_silly_ation (src/interface/ffi/src/main.zig,
||| built by src/interface/ffi/build.zig) and their safe wrappers. Every
||| `%foreign "C:<symbol>,librecon_silly_ation"` below names a symbol that
||| main.zig `export fn`s; tests/aspect_tests.sh (Aspect 3) fails if one does
||| not. Aligned 2026-10-27; the template had bound rsr_* in librsr, which
||| nothing built (ultraplan corpus row 3).

module Abi.Foreign

import Abi.Types
import Abi.Layout
import Data.Buffer
import Data.Maybe

%default total

--------------------------------------------------------------------------------
-- Library Lifecycle
--------------------------------------------------------------------------------

||| Raw FFI call to initialize the library (Zig: returns ?*Handle, null on failure)
%foreign "C:recon_silly_ation_init,librecon_silly_ation,recon_silly_ation.h"
prim__init : PrimIO AnyPtr

||| Raw FFI call to free library resources (Zig: accepts null)
%foreign "C:recon_silly_ation_free,librecon_silly_ation,recon_silly_ation.h"
prim__free : AnyPtr -> PrimIO ()

||| Raw FFI call: 1 if the handle is initialised, else 0
%foreign "C:recon_silly_ation_is_initialized,librecon_silly_ation,recon_silly_ation.h"
prim__isInitialized : AnyPtr -> PrimIO Bits32

||| Safe wrapper for initialization
export
init : IO (Maybe Handle)
init = do
  ptr <- primIO prim__init
  pure (createHandle ptr)

||| Safe wrapper for cleanup
export
free : Handle -> IO ()
free h = primIO (prim__free h.ptr)

||| Safe wrapper for the initialised check
export
isInitialized : Handle -> IO Bool
isInitialized h = do
  flag <- primIO (prim__isInitialized h.ptr)
  pure (flag /= 0)

--------------------------------------------------------------------------------
-- Core Operations
--------------------------------------------------------------------------------

||| Raw FFI call for main processing. The Zig side returns `Result` as a
||| c_int code (0 = ok), not a value: see Abi.Types.resultCode. The return
||| is 32 bits to match C `int` (Idris's `Int` is 64-bit, and the upper half
||| of the return register is unspecified for an `int` return). It is
||| `Bits32`, not `Int32`, because RefC in Idris2 0.7.0 cannot generate code
||| for an `Int32` foreign return; see Abi.Types.resultCode.
%foreign "C:recon_silly_ation_process,librecon_silly_ation,recon_silly_ation.h"
prim__process : AnyPtr -> Bits32 -> PrimIO Bits32

||| Safe wrapper. Right () on code 0; Left on any other known code; an
||| unknown code is reported as Error rather than guessed at.
export
process : Handle -> Bits32 -> IO (Either Result ())
process h input = do
  code <- primIO (prim__process h.ptr input)
  pure $ case fromCode code of
    Just Ok => Right ()
    Just r  => Left r
    Nothing => Left Error

--------------------------------------------------------------------------------
-- Status and Metrics
--------------------------------------------------------------------------------

||| Get the last error message, if any (Zig: thread-local, no handle
||| argument, static storage: never freed)
%foreign "C:recon_silly_ation_last_error,librecon_silly_ation,recon_silly_ation.h"
prim__lastError : PrimIO (Ptr String)

||| Library version string (static storage on the Zig side)
%foreign "C:recon_silly_ation_version,librecon_silly_ation,recon_silly_ation.h"
prim__version : PrimIO (Ptr String)

||| Build information string (static storage on the Zig side)
%foreign "C:recon_silly_ation_build_info,librecon_silly_ation,recon_silly_ation.h"
prim__buildInfo : PrimIO (Ptr String)

||| The calling thread's last error, if any
export
lastError : IO (Maybe String)
lastError = do
  p <- primIO prim__lastError
  pure $ if prim__nullPtr p /= 0 then Nothing else Just (prim__getString p)

||| The library's version string
export
version : IO String
version = map prim__getString (primIO prim__version)

||| The library's build information
export
buildInfo : IO String
buildInfo = map prim__getString (primIO prim__buildInfo)

--------------------------------------------------------------------------------
-- Reconcile (report-only, ADR 0002)
--------------------------------------------------------------------------------

||| Raw call with a base bundle. Each bundle is passed as a NUL-terminated
||| UTF-8 string together with its length in bytes, which is what the Zig
||| side reads. The result is findings/v0 JSON that must be freed with
||| prim__freeString, or null on error.
%foreign "C:recon_silly_ation_reconcile,librecon_silly_ation,recon_silly_ation.h"
prim__reconcile : String -> Bits32 -> String -> Bits32 -> Bits64 -> PrimIO (Ptr String)

||| The same symbol without a base bundle (base = NULL, length 0).
%foreign "C:recon_silly_ation_reconcile,librecon_silly_ation,recon_silly_ation.h"
prim__reconcileHead : String -> Bits32 -> AnyPtr -> Bits32 -> Bits64 -> PrimIO (Ptr String)

||| Free a string the library returned for the caller to free
%foreign "C:recon_silly_ation_free_string,librecon_silly_ation,recon_silly_ation.h"
prim__freeString : Ptr String -> PrimIO ()

||| The byte length of a string as the 32-bit length the seam takes, or
||| Nothing if it does not fit.
byteLength32 : String -> Maybe Bits32
byteLength32 s =
  let n = stringByteLength s in
  if n < 0 || n > 4294967295 then Nothing else Just (cast n)

||| Run reconcile v0 on a head bundle and an optional base bundle for PR
||| number `pr`. Right is the findings/v0 JSON; Left is the library's error
||| message. The returned string is copied before the library's copy is
||| freed, so nothing leaks and nothing is read after it is freed.
export
reconcile : (head : String) -> (base : Maybe String) -> (pr : Int64) ->
            IO (Either String String)
reconcile head base pr =
  case byteLength32 head of
    Nothing => pure (Left "Head bundle is longer than 4 GiB")
    Just hl => case base of
      Nothing => primIO (prim__reconcileHead head hl prim__getNullAnyPtr 0 (cast pr)) >>= takeResult
      Just b => case byteLength32 b of
        Nothing => pure (Left "Base bundle is longer than 4 GiB")
        Just bl => primIO (prim__reconcile head hl b bl (cast pr)) >>= takeResult
  where
    takeResult : Ptr String -> IO (Either String String)
    takeResult p =
      if prim__nullPtr p /= 0
        then do
          msg <- lastError
          pure (Left (fromMaybe "reconcile failed with no error message" msg))
        else do
          out <- pure (prim__getString p)
          primIO (prim__freeString p)
          pure (Right out)

||| Detailed error string helper, one line per Result constructor
export
errorDescription : Result -> String
errorDescription Ok = "Success"
errorDescription Error = "Generic error"
errorDescription InvalidParam = "Invalid parameter"
errorDescription OutOfMemory = "Out of memory"
errorDescription NullPointer = "Null pointer"

--------------------------------------------------------------------------------
-- Documentation
--------------------------------------------------------------------------------

||| Summary of ABI safety properties:
||| 1. All functions are total (total keyword enforced).
||| 2. Pointers are verified non-null before being wrapped in Handle.
||| 3. Abi.Layout proves C-ABI alignment for its example struct only. No
|||    struct crosses this seam by value: Handle is an opaque pointer.
||| 4. FFI boundary uses explicitly tagged types from Abi.Types, and the
|||    Result code table round-trips (Abi.Types.fromCodeResultCode)
|||    and is injective (Abi.Types.resultCodeInjective).
public export
abiSafetyGuarantees : String
abiSafetyGuarantees = "recon-silly-ation ABI: 4 stated safety properties for FFI integration"
