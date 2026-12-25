----------------------------------------------------------------------------------
-- Author: Denis Laurens 
-- 
-- Create Date: 01.04.2025 12:45:50
-- Design Name: 
-- Module Name: Top_Level - Behavioral
-- Project Name: 
-- Target Devices: XC7A35T
-- Tool Versions: 
-- Description:
--   Top level of the VIC-20 (NTSC) emulation:
--   * ClockGen       : 100 MHz board clock -> 50 MHz system clock (CLK50Mhz).
--   * Custom_6560    : VIC chip: video on a VGA 640x480 output (VDU) and sound
--                      on the Tone output (VIC_Sound). It also generates the
--                      CPU cycle enable E (~1.0156 MHz, 65 pulses per raster
--                      line), as the real 6560 does with phi2.
--   * r6502_tc       : 6502 CPU, clocked by CLK50Mhz gated by E (BUFGCE), so
--                      it runs one cycle per E pulse in the CLK50Mhz domain.
--   * AddressDecoder : CPU memory map, write enables, VIC memory selection.
--   * RAM (LOW_Mem)  : 32 KB RAM at $0000-$7FFF (CPU port A, VIC port B).
--   * HighMem        : 32 KB at $8000-$FFFF: characters, BASIC and KERNAL ROMs, and
--                      the cartridge area $A000-$BFFF, which the CPU can write
--                      only when bit 0 of the register $9C00 is 1.
--   * ColorRAM       : 1K x 4 color RAM at $9400-$97FF.
--   * VIA1 (VIA_R6522) : 6522 at $9110-$911F. CA1 receives the RESTORE key, its
--                      interrupt output drives the NMI of the CPU. Port A
--                      reads the joystick: up, down, left and fire.
--   * VIA2 (VIA_R6522) : 6522 at $9120-$912F. It scans the keyboard (port B =
--                      columns, port A = rows), its interrupt output drives the
--                      IRQ of the CPU. PB7 also reads the joystick: right.
--   * Keyboard       : PS/2 AZERTY keyboard seen as the VIC-20 key matrix, and its
--                      keypad as the joystick (8, 2, 4, 6 and 0 = fire).
--   * UART (MiniUART) : serial line to the PC (RX, TX), registers at $9C00-$9C03,
--                      115200 baud, 8 data bits, 2 stop bits, no parity. The register $9C00
--                      unlocks the cartridge area (bit 0) and hides the expansion
--                      RAM (bit 1), to make an unexpanded VIC-20.
--   The VIC reads its memories directly through the second port of the
--   dual-port RAMs, so the CPU and the VIC never share a bus.
--   Not connected: cassette and serial bus (the unused port inputs of the VIAs
--   are at '1').
-- 
-- Dependencies: define.vhd, characters.mem, basic.mem, kernal.mem
-- 
-- Revision:
-- Revision 0.01 - File Created
-- Additional Comments:
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.define.all;
library unisim;
use unisim.vcomponents.all;

entity Top_Level is
   generic ( -- Simulation only: unexpanded VIC-20 (see AddressDecoder)
             SIM_NO_EXPANSION : boolean := FALSE
           );
   port ( Reset       : in    std_logic;
          Clk         : in    std_logic; 
          Ps2_Clk     : in    std_logic; 
          Ps2_Data    : in    std_logic; 
          RX          : in    std_logic; 
          Tone        : out   std_logic; 
          TX          : out   std_logic; 
          VGA_HSYNC_n : out   std_logic; 
          VGA_VSYNC_n : out   std_logic;
          rgb         : out   std_logic_vector(11 downto 0) 
        );
end Top_Level;

architecture BEHAVIORAL of Top_Level is

-- clock signal
signal CLK50Mhz          : std_logic;
signal E                 : std_logic:='0';
signal CpuClk            : std_logic;   -- CLK50Mhz gated by E (BUFGCE)

-- CPU6502 signals
signal irq_n             : std_logic;
signal nmi_n             : std_logic;
signal nmi               : std_logic;
signal RW_n              : std_logic;
signal WEram             : std_logic_vector(0 downto 0);
signal data_o            : std_logic_vector(7 downto 0);
signal data_i            : std_logic_vector(7 downto 0);
signal CpuAddress        : std_logic_vector(15 downto 0);

-- Signals
signal Rst               : std_logic;
signal Rst_n             : std_logic;
signal Locked            : std_logic;
signal Rst_Sync          : std_logic_vector(1 downto 0) := "11";

-- Decoder
signal WEColor           : std_logic;
signal Cart_WE_i         : std_logic; -- 1 = cartridge area unlocked (register $9C00)
signal No_Exp            : std_logic; -- 1 = expansion RAM hidden (register $9C00, bit 1)
signal WEHigh_o          : std_logic; -- Write in the cartridge area
signal QColor_O          : std_logic_vector(3 downto 0);
signal QHigh_O           : std_logic_vector(7 downto 0);
signal QRam_O            : std_logic_vector(7 downto 0);

-- VDU
signal HSYNC_n           : std_logic; 
signal VSYNC_n           : std_logic; 
signal VDU_RW_n_o        : std_logic;
signal VDU_Color_o       : std_logic_vector(3 downto 0);
signal VDU_Q_i           : std_logic_vector(7 downto 0);
signal VDU_Register_o    : std_logic_vector(7 downto 0);
signal VDU_RAM_O         : std_logic_vector(7 downto 0);
signal VDU_QHigh_O       : std_logic_vector(7 downto 0);
signal VDU_Address       : std_logic_vector(13 downto 0);
signal LowVDU_Address    : std_logic_vector(14 downto 0);
signal HighVDU_Address   : std_logic_vector(14 downto 0);

-- Keyboard
signal Restore           : std_logic;                    -- RESTORE key, 0 = pressed
signal Joystick          : std_logic_vector(4 downto 0); -- 0 = pressed: fire, right, left, down, up
signal Row               : std_logic_vector(7 downto 0); -- Rows, 0 = key pressed
signal Col               : std_logic_vector(7 downto 0); -- Columns, 0 = selected
signal Row_Sel           : std_logic_vector(7 downto 0); -- Rows, 0 = driven low by VIA 2 (reverse scan)
signal Col_Key           : std_logic_vector(7 downto 0); -- Columns, 0 = key pressed (reverse scan)

-- UART
signal UART_Cs           : std_logic;                    -- Active high, $9C00-$9C03
signal QUART_o           : std_logic_vector(7 downto 0); -- Byte read by the CPU

-- VIA
signal VIA_Cs_n          : std_logic; 
signal PA1_In            : std_logic_vector(7 downto 0);
signal PB2_In            : std_logic_vector(7 downto 0);
signal PA2_Out           : std_logic_vector(7 downto 0);
signal PA2_OE            : std_logic_vector(7 downto 0);
signal VIA1_Qout         : std_logic_vector(7 downto 0);
signal VIA2_Qout         : std_logic_vector(7 downto 0);
signal PB2_Out           : std_logic_vector(7 downto 0);
signal PB2_OE            : std_logic_vector(7 downto 0);

begin

   -- Clock generator
   -- Clkin    => 100Mhz
   -- Clk_Out1 => 50Mhz
   SysClock : entity work.ClockGen
      port map (ClkIn    => Clk,
                Clk50Mhz => CLK50Mhz,
                Reset    => Reset,
                LOCKED   => Locked
               );
      
-- Reset
-- Rst is taken from a flip-flop rather than from the "not locked" inverter:
-- a LUT driving the asynchronous resets of the whole design is flagged by
-- Vivado (LUTAR-1). Two stages also synchronise the release of the reset
-- with CLK50Mhz, since LOCKED is asynchronous to it. The initial value keeps
-- the design in reset from configuration until the MMCM is locked.
process(CLK50Mhz)
begin
  if rising_edge(CLK50Mhz) then
    Rst_Sync <= Rst_Sync(0) & (not Locked);
  end if;
end process;
Rst   <= Rst_Sync(1);
Rst_n <= not Rst_Sync(1);

   VDU : entity work.Custom_6560
     Port map (Clk           => CLK50Mhz,
               P01           => E,
               Rst           => Rst,
               RW_n          => VDU_RW_n_o,
               Q_Color_i     => VDU_Color_o,
               A_Register_i  => CpuAddress(3 downto 0),
               Q_Mem_i       => VDU_Q_i,
               Q_Register_i  => data_O,
               Q_Register_o  => VDU_Register_o,
	           A_Mem         => VDU_Address,
               h_sync_n      => VGA_HSYNC_n, 
               v_sync_n      => VGA_VSYNC_n,
               Tone          => Tone,
               red           => rgb(11 downto 8),
               green         => rgb(7 downto 4),
               blue          => rgb(3 downto 0)
              ); 
              
   -- Keyboard: answers to the matrix scan done by VIA 2, in both directions, and
   -- gives the joystick
   PS2_Controler : entity work.Keyboard
     port map (Rst_n    => Rst_n,
               Clk      => Clk50Mhz,
               Restore  => Restore,
               Ps2_clk  => Ps2_Clk,
               Ps2_data => Ps2_Data, 
               Joystick => Joystick,              
               Row_Sel  => Row_Sel,
               Col_Out  => Col_Key,
               Row      => Row,
               Col      => Col
              );
 
 -- Keyboard columns, driven by port B of VIA 2. PB3 and PB7 select their column
 -- only when they are outputs, otherwise the column is not selected ('1')
 Col(2 downto 0) <= PB2_Out(2 downto 0);
 Col(6 downto 4) <= PB2_Out(6 downto 4);
 Col(3)          <= PB2_Out(3) when(PB2_OE(3)=ACTIF) else
                    '1';
 Col(7)          <= PB2_Out(7) when(PB2_OE(7)=ACTIF) else
                    '1';

 -- Keyboard rows driven low by port A of VIA 2: only the output bits at '0'. The
 -- KERNAL uses port A as inputs, some games (Donkey Kong) use it to scan the matrix
 Row_Sel         <= PA2_Out or (not PA2_OE);
   
    -- Mini UART: serial line to the PC, lock of the cartridge area, expansion RAM
    UART : entity work.MiniUART
     port map (Rst_n     => Rst_n,
               Clk       => Clk50Mhz,
               addr      => CpuAddress(1 downto 0),
               Cs        => UART_CS,
               Data_In   => data_o,
               RW_n      => RW_n,
               Rx        => RX,
               Data_Out  => QUART_o,
               Cart_WE   => Cart_WE_i,
               No_Exp    => No_Exp,
               TX        => TX
               );


   -- VIA 1: RESTORE key on CA1, interrupt on NMI. Joystick on port A,
   -- cassette and serial bus inputs at rest ('1')
   VIA1 : entity work.VIA_R6522
	 port map ( Phy2    => CpuClk,
                rst_n   => Rst_n,
                cs1     => CpuAddress(4),
                cs2_n   => VIA_Cs_n,
                Rw_n    => RW_n,
	            CA1     => Restore,
	            CB1     => '0',
	            CA2_In  => '0',
	            CB2_In  => '0',
	            RS      => CpuAddress(3 downto 0),
                Qin     => data_o,
                PA_In   => PA1_In,
                PB_In   => x"FF",
 	            IRQ_n   => nmi_n,
	            CA2_OE  => OPEN,
	            CB1_OE  => OPEN,
	            CB2_OE  => OPEN,
	            CA2_Out => OPEN,
	            CB1_Out => OPEN,
	            CB2_Out => OPEN,
	            PA_Out  => OPEN,
	            PA_OE   => OPEN,
	            PB_Out  => OPEN,
	            PB_OE   => OPEN,
	            QOut    => VIA1_Qout
	         );

-- PA5 = fire, PA4 = left, PA3 = down, PA2 = up. PA7, PA6 (cassette) and PA1, PA0
-- (serial bus) must stay at '1': at '0', LOAD"X",8 waits for ever
PA1_In <= "11"&Joystick(4)& Joystick(2 downto 0)&"11";

   -- VIA 2: keyboard scan (port B = columns, port A = rows), interrupt on IRQ
   VIA2 : entity work.VIA_R6522
	 port map ( Phy2    => CpuClk,
                rst_n   => Rst_n,
                cs1     => CpuAddress(5),
                cs2_n   => VIA_Cs_n,
                Rw_n    => RW_n,
	            CA1     => '0',
	            CB1     => '0',
	            CA2_In  => '0',
	            CB2_In  => '0',
	            RS      => CpuAddress(3 downto 0),
                Qin     => data_o,
                PA_In   => Row,
                PB_In   => PB2_In,
 	            IRQ_n   => irq_n,
	            CA2_OE  => OPEN,
	            CB1_OE  => OPEN,
	            CB2_OE  => OPEN,
	            CA2_Out => OPEN,
	            CB1_Out => OPEN,
	            CB2_Out => OPEN,
	            PA_Out  => PA2_Out,
	            PA_OE   => PA2_OE,
	            PB_Out  => PB2_Out,
	            PB_OE   => PB2_OE,
	            QOut    => VIA2_Qout
	         );

-- Column of the key when the game drives the rows. PB7 is also the joystick: right
PB2_In <= (Joystick(3) and Col_Key(7)) & Col_Key(6 downto 0); 	         
               
   -- CPU clock: CLK50Mhz only goes through during the E pulses (Phi2_En).
   -- One clock pulse per phi2 cycle, on the global clock network and
   -- aligned with CLK50Mhz: Vivado analyses the CPU in the same domain.
   -- See the multicycle constraints in the xdc file.
   CpuClk_Buf : BUFGCE
     port map (I  => CLK50Mhz,
               CE => E,
               O  => CpuClk
              );

   -- CPU 6502
   CPU : entity work.r6502_tc
     port map ( clk_clk_i   => CpuClk,
		        rst_rst_n_i => Rst_n, 
		        irq_n_i     => irq_n,
		        nmi_n_i     => nmi_n,
		        rdy_i       => '1',
	            so_n_i      => '1',
	            d_i         => data_i,
		        rd_o        => OPEN,
		        wr_n_o      => RW_n,
		        wr_o        => OPEN,
		        sync_o      => OPEN, 
		        d_o         => data_o,
		        a_o         => CpuAddress
               );
 
   -- Address decoder
   Decoder : entity work.AddressDecoder
     generic map (SIM_NO_EXPANSION => SIM_NO_EXPANSION)
     port map (E                 => E,
               RW_n              => RW_n,
               QColor_i          => QColor_o,
               QHigh_i           => QHigh_O,
               VDU_QHigh_i       => VDU_QHigh_O,
               VDU_RAM_i         => VDU_RAM_O,
               VDU_Register_i    => VDU_Register_o,
               Qram_i            => Qram_o,
               CpuAddress_i      => CpuAddress,
               VDU_Address_i     => VDU_Address,
               VIA1_Q_i          => VIA1_Qout,
               VIA2_Q_i          => VIA2_Qout,
               UART_Q_i          => QUART_o,
               WEColor_o         => WEColor,
               VDU_RW_n_o        => VDU_RW_n_o,
               WEram_o           => WEram,
               WEHigh_o          => WEHigh_o,
               Cart_WE_i         => Cart_WE_i,
               No_Exp_i          => No_Exp,
               VIA_Cs_n_o        => VIA_Cs_n,
               UART_Cs_o         => UART_CS,
               data_o            => data_i,
               VDU_Q_o           => VDU_Q_i
              );
               
   -- LOW_Mem  : 0x0000h..0x7FFFh
   LOW_Mem : entity work.RAM
     port map (CLKA  => CLK50Mhz,
               ADDRA => CpuAddress(14 downto 0),
               DOA   => QRam_O,
               DIA   => data_O,
               WEA   => WEram,
               CLKB  => CLK50Mhz,
               ADDRB => LowVDU_Address,
               DOB   => VDU_RAM_O,
               DIB   => x"00",
               WEB   => "0"
              ); 
              
   -- HighMem : 0x8000h..0xFFFFh (Characters ROM, BLK5, Basic, Kernal)
   HIGH_Mem : entity work.HighMem
     port map (ClkA  => CLK50Mhz,
               AddrA => CpuAddress(14 downto 0),
               WeA   => WEHigh_o,
               DiA   => data_o, 
               DoA   => QHigh_O,
               ClkB  => CLK50Mhz,
               AddrB => HighVDU_Address,
               DoB   => VDU_QHigh_O
              );
              
   -- Color RAM  : 0x9400h..0x97FFh
   Color_RAM : entity work.ColorRAM
     port map (CLKA  => CLK50Mhz,                 -- Port A : CPU
               ADDRA => CpuAddress(9 downto 0),   -- A9..A0 ($9400 + AddrA)
               DOA   => QColor_o,
               DIA   => data_o(3 downto 0),
               WEA   => WEColor,
               CLKB  => CLK50Mhz,                 -- Port B : VIC (read only)
               ADDRB => VDU_Address(9 downto 0),
               DOB   => VDU_Color_o
              );
              
LowVDU_Address  <= "00"&VDU_Address(12 downto 0); 
HighVDU_Address <= "000"&VDU_Address(11 downto 0);
  
end BEHAVIORAL;
