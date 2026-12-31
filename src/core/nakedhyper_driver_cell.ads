------------------------------------------------------------------------------
--  NakedHyper_Driver_Cell — Isolated Microkernel NIC Driver Cell Contract  --
--  100% SPARK_Mode => On, Zero Dynamic Heap.                               --
--                                                                          --
--  Binds a hardware NIC device to a dedicated Driver_Cell strictly         --
--  separated from the App_Cell (which holds TLS keys / KV state):          --
--    * Driver_Cell /= App_Cell (distinct partition IDs)                    --
--    * Driver_Cell holds exclusive IOMMU ownership of the NIC device       --
--    * DMA is denied to Hypervisor frames, App_Cell frames, and Free RAM   --
--    * Communication runs ONLY over two directed NakedHyper_Bus channels:  --
--        RX_Chan : Driver_Cell -> App_Cell                                 --
--        TX_Chan : App_Cell    -> Driver_Cell                              --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

with Interfaces;            use Interfaces;
with NakedHyper_Types;      use NakedHyper_Types;
with NakedHyper_Partitions; use NakedHyper_Partitions;
with NakedHyper_IOMMU;      use NakedHyper_IOMMU;
with NakedHyper_Bus;        use NakedHyper_Bus;

package NakedHyper_Driver_Cell is

   type Driver_Cell_Config is record
      Active      : Boolean     := False;
      Driver_Cell : Opt_Cell_ID := No_Cell;
      App_Cell    : Opt_Cell_ID := No_Cell;
      Device      : Device_ID   := 1;
      RX_Chan     : Channel_ID  := 1;
      TX_Chan     : Channel_ID  := 2;
      HW_Slot_ID  : Unsigned_32 := 0;
   end record;

   function Config_Well_Formed (Cfg : Driver_Cell_Config) return Boolean is
     (if not Cfg.Active then
         Cfg.Driver_Cell = No_Cell and then Cfg.App_Cell = No_Cell
      else
         Cfg.Driver_Cell in Cell_ID
         and then Cfg.App_Cell in Cell_ID
         and then Cfg.Driver_Cell /= Cfg.App_Cell
         and then Cfg.RX_Chan /= Cfg.TX_Chan);

   function Driver_Isolated_From_App
     (P   : Partition_Table;
      Cfg : Driver_Cell_Config) return Boolean
   is
     (Cfg.Active
      and then Config_Well_Formed (Cfg)
      and then (for all F in Frame_Index =>
                  not (Cell_Owns_Frame (P, Cfg.Driver_Cell, F)
                       and then Cell_Owns_Frame (P, Cfg.App_Cell, F))));

   --  Provision an isolated Driver Cell bound to one hardware NIC device and
   --  two unidirectional IPC channels (Driver->App RX, App->Driver TX).
   --  Device DMA stays quiesced (DMA_Enabled = False) until enabled separately.
   procedure Setup_Driver_Cell
     (P           : Partition_Table;
      T           : in out IOMMU_Table;
      B           : in out Bus_Table;
      Driver_Cell : Cell_ID;
      App_Cell    : Cell_ID;
      Dev         : Device_ID;
      HW_Slot_ID  : Unsigned_32;
      RX_Chan     : Channel_ID;
      TX_Chan     : Channel_ID;
      Cfg         : out Driver_Cell_Config;
      Status      : out Status_Code)
   with
     Global => null,
     Pre    => Partition_Well_Formed (P)
               and then IOMMU_Well_Formed (T)
               and then Bus_Well_Formed (B),
     Post   => IOMMU_Well_Formed (T)
               and then Bus_Well_Formed (B)
               and then Config_Well_Formed (Cfg)
               and then (if Status = Status_OK then
                            Cfg.Active
                            and then Driver_Isolated_From_App (P, Cfg)
                            and then T.Devices (Dev).Assigned
                            and then T.Devices (Dev).Owner = Driver_Cell
                            and then not T.Devices (Dev).DMA_Enabled
                            and then B.Channels (RX_Chan).Configured
                            and then B.Channels (RX_Chan).Producer = Driver_Cell
                            and then B.Channels (RX_Chan).Consumer = App_Cell
                            and then B.Channels (TX_Chan).Configured
                            and then B.Channels (TX_Chan).Producer = App_Cell
                            and then B.Channels (TX_Chan).Consumer = Driver_Cell
                         else
                            not Cfg.Active);

   --  Verify that a DMA transaction from the Driver Cell's device is strictly
   --  contained inside Driver_Cell's Normal WB Read-Write frames (never
   --  Hypervisor RAM, never App_Cell key/data RAM, never Free RAM).
   function Authorize_Driver_DMA
     (P        : Partition_Table;
      T        : IOMMU_Table;
      Cfg      : Driver_Cell_Config;
      Target_F : Frame_Index;
      Is_Write : Boolean) return Boolean
   with
     Global => null,
     Pre    => Partition_Well_Formed (P)
               and then IOMMU_Well_Formed (T)
               and then Config_Well_Formed (Cfg),
     Post   => (if Authorize_Driver_DMA'Result then
                   Cfg.Active
                   and then Target_F not in Hypervisor_Frame_Index
                   and then P.Frames (Target_F).Kind = Frame_Cell
                   and then P.Frames (Target_F).Owner = Cfg.Driver_Cell
                   and then P.Frames (Target_F).Owner /= Cfg.App_Cell);

   --  Fault-containment primitive: quiesce the Driver Cell's NIC DMA without
   --  disturbing the App Cell's frames or keys.
   procedure Quiesce_Driver_Cell
     (T   : in out IOMMU_Table;
      Cfg : Driver_Cell_Config)
   with
     Global => null,
     Pre    => IOMMU_Well_Formed (T)
               and then Config_Well_Formed (Cfg),
     Post   => IOMMU_Well_Formed (T)
               and then (if Cfg.Active then
                            All_Cell_Devices_Quiesced (T, Cfg.Driver_Cell));

end NakedHyper_Driver_Cell;
