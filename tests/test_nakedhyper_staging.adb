with Ada.Text_IO;        use Ada.Text_IO;
with Interfaces;         use Interfaces;
with NakedHyper_Types;   use NakedHyper_Types;
with NakedHyper_Crypto;  use NakedHyper_Crypto;
with NakedHyper_Staging; use NakedHyper_Staging;

procedure Test_NakedHyper_Staging is
   type Stg_Ptr is access Staging_Buffer;
   S : constant Stg_Ptr := new Staging_Buffer;

   Seed : constant Bytes_32 :=
     (16#4E#, 16#41#, 16#4B#, 16#45#, 16#44#, 16#48#, 16#59#, 16#50#,
      16#45#, 16#52#, 16#5F#, 16#52#, 16#4F#, 16#4F#, 16#54#, 16#5F#,
      16#53#, 16#45#, 16#45#, 16#44#, 16#5F#, 16#32#, 16#30#, 16#32#,
      16#36#, 16#5F#, 16#56#, 16#31#, 16#5F#, 16#4B#, 16#45#, 16#59#);
   Wrong_Seed : constant Bytes_32 := (others => 16#77#);

   PK       : Bytes_32;
   Img      : Byte_Array (1 .. 256) := (others => 0);
   Sha      : Bytes_32;
   Manifest : Cell_Manifest_Bytes;
   St       : Status_Code;
   Entry_PA : Unsigned_64;
   Ver_Seq  : Unsigned_64;
   Out_Sha  : Bytes_32;

   procedure Check (Cond : Boolean; Msg : String) is
   begin
      if not Cond then
         Put_Line ("[FAIL] " & Msg);
         raise Program_Error with Msg;
      end if;
   end Check;
begin
   Derive_Ed25519_Public_Key (Seed, PK);

   --  Build minimal valid ELF64 x86_64 ET_EXEC header with entry=0x0020_0000
   Img (1) := 16#7F#; Img (2) := Character'Pos ('E');
   Img (3) := Character'Pos ('L'); Img (4) := Character'Pos ('F');
   Img (5) := 2;  -- 64-bit
   Img (6) := 1;  -- little-endian
   Img (17) := 2; -- ET_EXEC
   Img (19) := 62; -- EM_X86_64
   Img (27) := 16#20#; -- e_entry = 0x0020_0000 (little-endian)
   Compute_SHA256 (Img, Sha);
   Sign_Cell_Manifest (Seed, 1, 5, Sha, Manifest);

   --  1. Valid chunked upload (2 x 128B chunks) -> verify OK
   Init_Staging (S.all);
   Begin_Stage (S.all, 1, 256, Sha, 5, St);
   Check (St = Status_OK, "begin stage");
   Write_Stage_Chunk (S.all, 0, Img (1 .. 128), St);
   Check (St = Status_OK, "chunk 1");
   Write_Stage_Chunk (S.all, 128, Img (129 .. 256), St);
   Check (St = Status_OK, "chunk 2");
   Verify_And_Validate_Stage
     (S.all, PK, 4, Manifest, Arch_X86_64_SVM, Entry_PA, Ver_Seq, Out_Sha, St);
   Check (St = Status_OK and then Entry_PA = 16#0020_0000# and then Ver_Seq = 5, "verified x86_64 ELF64");

   --  2. Reject out-of-bounds chunk
   Begin_Stage (S.all, 1, 256, Sha, 5, St);
   Write_Stage_Chunk (S.all, 200, Img (1 .. 128), St);
   Check (St = Status_Out_Of_Capacity, "reject out-of-bounds chunk");

   --  3. Reject tampered image (SHA-256 mismatch) & zeroize staging
   Begin_Stage (S.all, 1, 256, Sha, 5, St);
   Write_Stage_Chunk (S.all, 0, Img (1 .. 128), St);
   declare
      Bad : Byte_Array (1 .. 128) := Img (129 .. 256);
   begin
      Bad (1) := Bad (1) xor 16#FF#;
      Write_Stage_Chunk (S.all, 128, Bad, St);
   end;
   Verify_And_Validate_Stage
     (S.all, PK, 4, Manifest, Arch_X86_64_SVM, Entry_PA, Ver_Seq, Out_Sha, St);
   Check (St = Status_Manifest_Invalid and then S.State = Stage_Idle, "reject tampered image");

   --  4. Reject wrong signing key
   Sign_Cell_Manifest (Wrong_Seed, 1, 5, Sha, Manifest);
   Begin_Stage (S.all, 1, 256, Sha, 5, St);
   Write_Stage_Chunk (S.all, 0, Img (1 .. 128), St);
   Write_Stage_Chunk (S.all, 128, Img (129 .. 256), St);
   Verify_And_Validate_Stage
     (S.all, PK, 4, Manifest, Arch_X86_64_SVM, Entry_PA, Ver_Seq, Out_Sha, St);
   Check (St /= Status_OK and then S.State = Stage_Idle, "reject wrong signer");

   --  5. Reject architecture mismatch (x86_64 image sent to ARM64 target)
   Sign_Cell_Manifest (Seed, 1, 5, Sha, Manifest);
   Begin_Stage (S.all, 1, 256, Sha, 5, St);
   Write_Stage_Chunk (S.all, 0, Img (1 .. 128), St);
   Write_Stage_Chunk (S.all, 128, Img (129 .. 256), St);
   Verify_And_Validate_Stage
     (S.all, PK, 4, Manifest, Arch_ARM64_EL2, Entry_PA, Ver_Seq, Out_Sha, St);
   Check (St = Status_Manifest_Invalid and then S.State = Stage_Idle, "reject arch mismatch");

   --  6. Reject rollback (Build_Seq 5 <= Installed_Seq 5)
   Begin_Stage (S.all, 1, 256, Sha, 5, St);
   Write_Stage_Chunk (S.all, 0, Img (1 .. 128), St);
   Write_Stage_Chunk (S.all, 128, Img (129 .. 256), St);
   Verify_And_Validate_Stage
     (S.all, PK, 5, Manifest, Arch_X86_64_SVM, Entry_PA, Ver_Seq, Out_Sha, St);
   Check (St = Status_Rollback_Blocked and then S.State = Stage_Idle, "reject rollback");

   Put_Line ("[ALL PASS] NakedHyper_Staging (chunks, SHA-256, Ed25519 manifest, rollback, ELF64 ABI).");
end Test_NakedHyper_Staging;
