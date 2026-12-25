----------------------------------------------------------------------------------
-- Author: D Laurens
--
-- Create Date:    09:37:14 11/12/2026
-- Design Name:
-- Module Name:    VDU - Behavioral
-- Project Name:
-- Target Devices: XC7A35T
-- Tool versions:
-- Description:
--   Video part of the VIC chip (MOS 6560, NTSC) of the VIC-20, with a VGA
--   640x480@60 output. The sound part is in VIC_Sound; Custom_6560 connects both.
--   * Generates the VGA timing (800 x 525 at 25 MHz, from CLK50 / 2).
--   * Emulates the VIC raster counter (261 NTSC lines mapped on the 525 VGA
--     lines, see "RASTER COUNTER" below) and the CPU cycle enable P01
--     (65 pulses per raster line, about 1.0156 MHz).
--   * Reads the screen matrix, the color RAM and the character patterns
--     through its own 14-bit VIC address bus (A_Mem / Q_Mem_i / Q_Color_i)
--     and draws the characters: one VIC pixel = 3 VGA pixels wide and
--     2 VGA lines high.
--   * Colors: border, background, character colors (color RAM), reverse
--     video and multicolor mode, through the 16-color VIC palette.
--   * VGA outputs (red, green, blue, h_sync_n, v_sync_n) all come from
--     flip-flops loaded on the same 25 MHz edge: video and syncs are
--     aligned by construction.
--   * Holds the 16 registers $9000-$900F (CR0..CRF), readable and writable
--     by the CPU. The sound registers $900A-$900E are sent to VIC_Sound
--     through the Reg_900A..Reg_900E outputs.
--   Not emulated yet: interlace, light pen and paddles.
--
-- Dependencies: define.vhd
--
-- Revision:
-- Revision 0.01 - File Created
-- Revision 0.02 - Video only: sound registers sent to VIC_Sound
-- Additional Comments:
--
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.define.all;

entity VDU is
    Port ( Clk           : in  std_logic;                        -- 50 MHz system clock
           Rst           : in  std_logic;                        -- synchronous reset, active high
           RW_n          : in  std_logic;                        -- register write strobe ('0' = write)
           Q_Color_i     : in  std_logic_vector(3 downto 0);     -- color RAM data (read with the screen code)
           A_Register_i  : in  std_logic_vector(3 downto 0);     -- register number (CPU A3..A0)
           Q_Mem_i       : in  std_logic_vector(7 downto 0);     -- data read on the VIC address bus
           Q_Register_i  : in  std_logic_vector(7 downto 0);     -- data written by the CPU
	       P01           : out std_logic;                        -- CPU cycle enable (one 50 MHz clock wide)
           h_sync_n      : out std_logic;                        -- VGA horizontal sync, active low
           v_sync_n      : out std_logic;                        -- VGA vertical sync, active low
           red           : out std_logic_vector(3 downto 0);     -- VGA video, 4 bits per color
           green         : out std_logic_vector(3 downto 0);
           blue          : out std_logic_vector(3 downto 0);
           Q_Register_o  : out std_logic_vector(7 downto 0);     -- register read by the CPU
           Reg_900A      : out std_logic_vector(7 downto 0);     -- to VIC_Sound: voice 1 (bass)
           Reg_900B      : out std_logic_vector(7 downto 0);     -- to VIC_Sound: voice 2 (alto)
           Reg_900C      : out std_logic_vector(7 downto 0);     -- to VIC_Sound: voice 3 (soprano)
           Reg_900D      : out std_logic_vector(7 downto 0);     -- to VIC_Sound: noise
           Reg_900E      : out std_logic_vector(7 downto 0);     -- to VIC_Sound: volume (bits 3-0, bits 7-4 = 0)
	       A_Mem         : out std_logic_vector(13 downto 0)     -- VIC address bus (16 KB)
         );
end VDU;

architecture Behavioral of VDU is

------------ CONSTANTS ---------------------
constant ACTIF              : std_logic := '1';
constant INACTIF            : std_logic := '0';

constant h_Count_Max        : integer := 799;
constant v_Count_Max        : integer := 524;

-- Timing constants for the synchronization signals
-- Resolution 640*480, 60Hz refresh rate, 25Mhz pixel clock
-- The constants are cumulated from the end of the visible part: each one is the
-- end of its area. The back porch constants are not used by the code.
--
-- Horizontal synchronization signals
--
--  _______________________________________________                      _______________
-- |                                               |____________________|
--                  H_VIDEO         H_FRONT_PORCH     H_HORIZ_SYNC        H_BACK_PORCH
--
constant H_FRONT_PORCH      : integer := 16;
constant H_HORIZ_SYNC       : integer := H_FRONT_PORCH + 96;
constant H_BACK_PORCH       : integer := H_HORIZ_SYNC + 48;
constant H_INCREMENT        : integer := 698;    -- h_Count value where v_Count changes (inside the hsync pulse)
constant H_VIDEO            : integer := 640;
--
-- Vertical synchronization signals
--
--  _______________________________________________                      _______________
-- |                                               |____________________|
--                  V_VIDEO         V_FRONT_PORCH     V_HORIZ_SYNC        V_BACK_PORCH
--
constant V_FRONT_PORCH      : integer := 10;
constant V_HORIZ_SYNC       : integer := V_FRONT_PORCH + 2;
constant V_BACK_PORCH       : integer := V_HORIZ_SYNC + 33;
constant V_VIDEO            : integer := 480;

-- 25 MHz clock enable (VGA pixel rate), see "25 MHz CLOCK ENABLE" below
signal Clk25_En             : std_logic := INACTIF;
-- Horizontal counter
signal h_Count              : integer range 0 to 799;
-- Vertical counter
signal v_Count              : integer range 0 to 524;
-- Pixel Counter: bit of the character pattern being displayed (7 = left pixel)
signal Pixel                : integer range 0 to 7;
-- Sync signals decoded from the counters
signal h_sync_n0            : std_logic;
signal v_sync_n0            : std_logic;

-- The 16 VIC registers CR0..CRF ($9000-$900F), as written by the CPU
type Reg_t is array(0 to 15) of std_logic_vector(7 downto 0);
signal Regs : Reg_t;

-- Raster signals
signal RstPhy               : std_logic;                         -- re-phases the P01 generator at each VIC line start
signal Raster               : unsigned(8 downto 0):="000011100"; -- VIC raster line (0..260)
signal RasterState          : integer range 0 to 3;              -- position in the VGA frame, see the raster process

-- Sequencer
signal ToggleRow            : std_logic;                     -- toggles at each VGA line: 1 raster line = 2 VGA lines
signal EndDisp              : std_logic;                     -- all the character rows are displayed
signal RowOccurs            : std_logic;                     -- last VGA line of the last pixel line of a character
signal ColOccurs            : std_logic;                     -- last column of the line reached
signal EndOfDisplaying      : std_logic;                     -- all the character rows are done
signal Border               : std_logic;                     -- ACTIF inside the character area, INACTIF = border
signal QColor               : std_logic_vector(3 downto 0);  -- color RAM nibble, captured with the screen code (states 1 / 4)
signal QColor_D             : std_logic_vector(3 downto 0);  -- QColor delayed by one tick: aligned with QCharacter / Pixel
signal QCharacter           : std_logic_vector(7 downto 0);  -- pattern byte being displayed

signal Row                  : unsigned(3 downto 0);          -- pixel line inside the character (0..7, or 0..15 in 8x16)
signal Col                  : unsigned(6 downto 0);          -- column in the line, same width as Nb_Columns
signal RowCounter           : unsigned(5 downto 0);          -- number of character rows already displayed
signal Col_Start            : unsigned(10 downto 0);         -- cell number of the first column of the current row
signal Cell                 : unsigned(10 downto 0);         -- cell number in the screen matrix, added to the screen base address
signal Y_Origin             : unsigned(8 downto 0);          -- first raster line of the screen (CR1 x 2)
signal State                : integer range 0 to 7;          -- sequencer state, decoded from h_Count and Pointer
signal Pointer              : integer range 0 to 25;         -- sequencer position (see the State decoding)
signal X_Origin             : integer range 0 to 1023;       -- h_Count of state 1; 1st pixel shown at h_Count = X_Origin + 2

-- CR0 $9000 : horizontal origin
signal Interlace            : std_logic;                     -- 1 = interlace mode
signal Screen_X_Origin      : unsigned(6 downto 0);          -- X origin in steps of 4 VIC pixels

-- CR1 $9001 : vertical origin
signal Screen_Y_Origin      : unsigned(7 downto 0);          -- Y origin in steps of 2 raster lines

-- CR2 $9002 : number of columns + bit 9 of the screen address
signal Video_Addr_9         : std_logic;                     -- bit 9 of the screen address AND of the color RAM
signal Nb_Columns           : unsigned(6 downto 0);          -- number of columns (22 by default)

-- CR3 $9003 : number of rows + character size
-- bit 7 : raster bit 0, READ ONLY (taken from the raster counter)
signal Nb_Rows              : unsigned(5 downto 0);          -- number of character rows (23)
signal Char_8x16            : std_logic;                     -- 0 = 8x8, 1 = 8x16

-- CR4 $9004 : raster bits 8-1, READ ONLY (not stored)

-- CR5 $9005 : addresses of the screen and of the character generator
signal Video_Addr_13_10     : std_logic_vector(3 downto 0);  -- bits 13-10 of the screen address
signal Char_Addr_13_10      : std_logic_vector(3 downto 0);  -- bits 13-10 of the character address

-- CR6 $9006 / CR7 $9007 : light pen X / Y, READ ONLY
-- CR8 $9008 / CR9 $9009 : paddles X / Y, READ ONLY

-- CRA..CRD $900A-$900D : sound (bit 7 = on, bits 6-0 = frequency), used by VIC_Sound
signal Bass_On              : std_logic;
signal Bass_Freq            : unsigned(6 downto 0);
signal Alto_On              : std_logic;
signal Alto_Freq            : unsigned(6 downto 0);
signal Soprano_On           : std_logic;
signal Soprano_Freq         : unsigned(6 downto 0);
signal Noise_On             : std_logic;
signal Noise_Freq           : unsigned(6 downto 0);

-- CRE $900E : auxiliary color + volume
signal Aux_Color            : std_logic_vector(3 downto 0);  -- auxiliary color (multicolor)
signal Volume               : unsigned(3 downto 0);          -- volume 0..15, used by VIC_Sound

-- CRF $900F : background and border colors
signal Background_Color     : std_logic_vector(3 downto 0);  -- screen background color
signal Normal_Video         : std_logic;                     -- 1 = normal, 0 = reverse video
signal Border_Color         : std_logic_vector(2 downto 0);  -- border color (8 colors only)

type VIC_Palette_t is array(0 to 15) of std_logic_vector(11 downto 0);
-- Format : R(11..8) & G(7..4) & B(3..0), i.e. red / green / blue output
-- ports, wired through Custom_6560 to rgb(11..8) / rgb(7..4) / rgb(3..0) in
-- Top_Level, which are the red / green / blue pins in the xdc.
constant VIC_PALETTE : VIC_Palette_t := (x"000", x"FFF", x"921", x"6DE", x"B5C", x"4A3", x"42A", x"BD5",   --  0 to  7
                                         x"B73", x"FA7", x"C65", x"AFF", x"F8F", x"8E7", x"86E", x"FF8");  --  8 to 15

begin

--------------------------------------------------------------------------------
--                         25 MHz CLOCK ENABLE (Clk25_En)                     --
--------------------------------------------------------------------------------
-- The whole VDU is clocked by Clk (50 MHz) only. The VGA pixel rate
-- (25 MHz) is not a clock: it is this enable, one Clk period wide, active
-- on every second Clk edge. It is made here and only here.
--
-- All the 25 MHz processes (raster counter, h / v counters, sequencer) are
-- written as:
--     if rising_edge(Clk) then
--       if (Clk25_En=ACTIF) then ... end if;
--     end if;
-- so that:
--   * they always work on the same Clk edges, by construction;
--   * the design stays in one clock domain (Clk on the global clock
--     network): no clock is made by logic, and Vivado analyses every path
--     without any special constraint;
--   * the enable can be seen in the simulation waves.
--
-- Reset: Clk25_En is held ACTIF while Rst is active, so that the 25 MHz
-- processes, which only read Rst when Clk25_En is ACTIF, are reset on every
-- clock. When Rst is released, Clk25_En starts toggling from ACTIF, which
-- gives a known phase: 1st clock after the reset INACTIF, 2nd ACTIF, ...
--
-- The other rates of the VDU follow the same rule: P01 (CPU cycle) is also
-- an enable on Clk, made by the fractional divider below.
--------------------------------------------------------------------------------
process(Clk)
begin
  if rising_edge(Clk) then
    if (Rst=ACTIF) then
      Clk25_En <= ACTIF;
    --
    else
      Clk25_En <= not Clk25_En;
    end if;
  end if;
end process;

--------------------------------------------------------------------------------
--                    CPU CYCLE ENABLE P01 (phi2 equivalent)                  --
--------------------------------------------------------------------------------
-- A 6560 (NTSC) line is 65 CPU cycles. Here it lasts 2 VGA lines = 3200 clocks
-- at 50 MHz. P01 is the cycle enable of the CPU (through the BUFGCE of
-- Top_Level) and the time base of VIC_Sound.
-- Fractional divider (same idea as a Bresenham line): 65 is added to the
-- accumulator at each 50 MHz clock; each time it goes past 3200, 3200 is
-- removed and one P01 pulse is sent, i.e. one pulse every 49 or 50 clocks.
-- RstPhy restarts the accumulator at each VIC line start, so the CPU cycles
-- always start at the same place in the raster line.
-- The restart value is 195 (3 x 65): the pulses come 2 clocks earlier than with
-- 65, so that the 65th one is sent just before the next restart (with 65 it was
-- lost, and a line had only 64 pulses).
-- Result: 65 pulses per raster line, i.e. about 1.0156 MHz (1.0227 MHz on a real
-- NTSC VIC-20).
--
-- Fast version for simulation only (commented out): 65 pulses per 160 clocks,
-- the CPU runs at about 20 MHz and the KERNAL boots 20 times faster.
process(CLK)
variable Acc : integer range 0 to 3200:=0;
begin
  if rising_edge(CLK) then
    p01 <= '0';
    -- Start of a VIC line: 195 and not 65, to keep the 65th pulse (see above)
    if(RstPhy=ACTIF) then
      Acc := 195;
    --
    elsif(Acc>=3200-65) then
      Acc := Acc - (3200 - 65);
      p01 <= '1';
    --
    else
      Acc := Acc + 65;
    end if;
  end if;
end process;

--------------------------------------------------------------------------------
--                          RASTER COUNTER (CR3 bit 7, CR4)                   --
--------------------------------------------------------------------------------
-- The 6560 (NTSC) generates 261 lines of 65 cycles; each cycle is 4 VIC
-- pixels, so one VIC line is 260 pixels and lasts 64 us. Here the picture
-- is sent to a VGA 640x480@60 monitor (800 x 525 per frame at 25 MHz,
-- 32 us per line), so the VIC timing is mapped onto the VGA timing:
--
--   * Vertical  : one VIC raster line = 2 VGA lines (64 us = 2 x 32 us).
--   * Horizontal: one VIC pixel = 3 VGA pixels (= 6 CLK50 periods);
--                 260 VIC pixels use 780 of the 800 VGA pixels of a line.
--                 The x3 / x2 ratio keeps the real NTSC pixel aspect: on a
--                 TV the VIC pixel clock (4.09 MHz) is 1/3 of the NTSC
--                 square-pixel rate (12.27 MHz), so VIC pixels are 1.5
--                 times wider than they are tall.
--
-- VIC line start (Line_Start):
--   Placed in the hidden part of each odd VGA line, about 12 VGA pixels
--   (4 VIC pixels) before the first visible pixel of the next even line
--   (h ~ 788). The raster increments there, together with cycle 0 and the
--   reset of the P01 accumulator. CR0 (screen X origin) counts from this
--   point, so VIC pixels 4..~217 are visible, as on the reference emulator.
--
-- Vertical origin (L0 = 28):
--   Raster line n is displayed on VGA lines 2*(n-28) and 2*(n-28)+1, so
--   rasters 28..260 fill VGA lines 0..465 (233 lines, as on the emulator).
--   Rasters 5..27 fall in the VGA blanking. A small CR1 therefore cuts the
--   top of the screen (CR1 < 14), and a screen going past raster 260 is cut
--   at the bottom and does not wrap to the next frame, like the real chip.
--
-- Why the raster is held at 260:
--   A VGA frame has 525 lines, but 261 NTSC lines only need 522. To start
--   every frame with raster 28 on VGA line 0, a line start is also needed
--   at the end of VGA line 524 (the last NTSC line lasts only one VGA
--   line). This gives 263 line starts per frame for 261 raster values, so
--   two of them must be absorbed:
--     - at the line starts of VGA lines 465 and 467 the raster stays at
--       260 (VGA lines 466..469 are below the screen: border color),
--     - raster 0 starts on VGA line 470, rasters 0..26 use 2 VGA lines each,
--       raster 27 uses only VGA line 524,
--     - the raster is forced to 27 at the start of VGA line 524, then to 28
--       after its visible part (h_Count = 685): this re-synchronises the VIC
--       frame to the VGA frame.
--
--   VGA lines  | Raster          | Display
--   -----------+-----------------+---------------------------
--   0..463     | 28..259         | picture (2 VGA lines each)
--   464..465   | 260             | border
--   466..469   | 260 (held)      | border
--   470..523   | 0..26           | border (screen if CR1 < 3), blanking from 480
--   524        | 27 (1 VGA line) | blanking
--
-- Side effect: the frame rate follows the VGA (59.5 Hz instead of about
-- 60.3 Hz on a real NTSC VIC-20). The 60 Hz IRQ comes from VIA #2 timer 1
-- and does not depend on the raster; only programs synchronised on the
-- raster see a slightly longer frame, with no visible effect.
--
-- Implementation:
--   Clk25_En : the process runs at 25 MHz (one 50 MHz clock out of two), as
--            the h / v counters.
--   A      : VGA line parity. It toggles at each candidate line start
--            (h_Count = h_Count_Max-13); the raster increments, and RstPhy
--            re-phases P01, only every second VGA line.
--   B      : set at the start of the last VGA line (RasterState = 0). It allows
--            the forced raster 28 at the end of this line; it blocks the next increment and the next
--            RstPhy coming from A, then it is cleared, so that the forced
--            raster 28 lasts its full 2 VGA lines.
--   RasterState (decoded from v_Count below):
--            0 = last VGA line (524) : frame re-synchronisation,
--            1 = VGA lines 466..469  : raster held at 260,
--            2 = VGA lines 470..471  : raster cleared to 0 (new NTSC frame),
--            3 = all the other lines : normal increment.
--------------------------------------------------------------------------------
process(Rst, CLK)
variable A      : std_logic;
variable B      : std_logic;
begin
  if rising_edge(CLK) then
    if (Clk25_En=ACTIF) then
      RstPhy <= INACTIF;
      if(Rst=ACTIF) then
        A      := INACTIF;
        B      := INACTIF;
        Raster <= "000011100"; -- 28
      --
      else
        -- End of VGA line 524: the VIC frame is re-synchronised to the VGA frame
        if (V_Count=v_Count_Max and h_Count=H_INCREMENT-13 and B='1') then
          RstPhy <= ACTIF;
          A      := ACTIF;
          Raster <= "000011100";  -- start of the NTSC frame (raster 28 on VGA line 0)

        -- Raster counter
        elsif(h_Count=h_Count_Max-13) then
          if(B=INACTIF) then
            RstPhy <= A;
          end if;
          A := not A;

          case RasterState is
            when 0 =>
              RstPhy <= ACTIF;
              A      := '0';
              B      := ACTIF;
              Raster <= "000011011";      -- re-synchronisation at each VGA frame (raster 27)
            --
            when 1 =>
              null;                       -- held at 260: absorbs the extra line starts
            --
            when 2 =>
              Raster <= (others => '0');  -- start of the NTSC frame (raster 0)
            --
            when others =>
              if(A=INACTIF) then
                if(B=INACTIF) then
                  Raster <= Raster + 1;
                end if;
               B := INACTIF;
              end if;
          end case;
        end if;
      end if;
    end if;
  end if;
end process;

-- Raster state selecting
RasterState <= 0 when(V_Count=v_Count_Max) else
               1 when(V_Count>465 and V_Count<470) else
               2 when(V_Count=470 or V_Count=471) else
               3;

-----------------------------------------------------
-- Horizontal and vertical line counter management --
-----------------------------------------------------
-- h_Count : 0..799, pixel in the VGA line (0..639 visible).
-- v_Count : 0..524, VGA line (0..479 visible). It changes when
--           h_Count = H_INCREMENT (698), i.e. inside the horizontal sync
--           pulse, after the visible part of the line.
-- Clk25_En: both counters run at 25 MHz (one 50 MHz clock out of two).
process(Rst, Clk)
begin
  -- 50 MHz clock, 25 MHz enable (Clk25_En)
  if Rising_edge(Clk) then
    if (Clk25_En=ACTIF) then
      if(Rst=ACTIF) then
        h_Count <= 0;
        v_Count <= 0;
      --
      else
        -- Increment the h_Count counter
	    if (h_Count=h_Count_Max) then
	      h_Count <= 0;
	    --
	    else
	      h_Count <= h_Count + 1;
	    end if;
        -- Increment the v_Count counter
	    if (h_Count=H_INCREMENT) then
	      if (V_Count=V_Count_Max) then
	        v_Count <= 0;
	      --
	      else
	        v_Count <= v_Count + 1;
	      end if;
	    end if;
	  end if;
    end if;
  end if;
end process;

--------------------------------------------------------------------------------
--                       CHARACTER FETCH AND DISPLAY SEQUENCER                --
--------------------------------------------------------------------------------
-- Runs at 25 MHz (Clk25_En). One VIC pixel = 3 ticks, one character
-- (8 pixels) = 24 ticks.
--
-- For each character, two memory reads are done on the VIC bus:
--   1. Screen matrix : address = (CR5 bits 7-4 & CR2 bit 7) x 512 + Cell
--                      -> Q_Mem_i = screen code, Q_Color_i = its color
--                      (the color RAM is addressed with the same bits 9..0).
--                      It is an addition, not a concatenation: a screen of more
--                      than 512 cells (23 x 23 = 529 in Jupiter Lander) carries
--                      into bit 9. With a 9-bit Cell, the cells after 511 showed
--                      the first row of the screen again.
--   2. Pattern       : address = (CR5 bits 3-0) x 1024 + code x 8 + Row
--                      (code x 16 + Row in 8x16 mode)
--                      -> Q_Mem_i = the 8 pixels of the character line.
-- A_Mem is registered at the end of the process, and the memories have one
-- clock of latency, so the data of an address set at tick n is read at
-- tick n+1.
--
-- State is decoded from h_Count and Pointer (see the "State" assignment):
--   State 0 (h_Count = X_Origin-1) : screen address of the 1st character.
--   State 1 (h_Count = X_Origin)   : pattern address of the 1st character,
--                                    color captured, Pointer <= 0.
--   State 2 (Pointer = 0)          : pattern byte loaded (Q_Ram), Pixel <= 7.
--                                    End of the line (ColOccurs, or h_Count
--                                    past the visible part): Pointer <= 25.
--                                    Otherwise next cell, Pointer <= 1.
--   State 7 (Pointer = 1..21)      : Pointer + 1 while the pixels are shown.
--   State 3 (Pointer = 22)         : screen address of the next character.
--   State 4 (Pointer = 23)         : pattern address of the next character,
--                                    color captured, Pointer <= 0.
--   State 5 (Pointer = 24)         : idle, waits for h_Count = X_Origin-1
--                                    (also forced while EndDisp is set).
--   State 6 (Pointer = 25)         : end of the VGA line: waits for the hsync,
--                                    then updates Row / Cell / RowCounter
--                                    and goes back to Pointer = 24.
--
-- Vertical: the display starts when Raster >= Y_Origin. Before that, all
-- the counters are cleared (top of the frame). Each pixel line of a
-- character is displayed on 2 VGA lines (ToggleRow): the same cells
-- (Cell <= Col_Start) are read again, and Row increments every second VGA
-- line. After the last pixel line of the character (RowOccurs), the next
-- character row starts (Col_Start and Cell <= Col_Start + Nb_Columns). The
-- display stops (EndDisp) when Nb_Rows rows are done.
-- The counters are also cleared on the last raster line (260), so that a
-- screen with Y_Origin = 0 starts again at each frame.
--
-- Screen wider than the VGA line (CR0 + 2 x columns > 63): the line is cut at
-- the first character that starts after the visible part. Otherwise state 6
-- would miss the hsync, and each VGA line would be followed by an empty one
-- (picture twice as high).
--------------------------------------------------------------------------------
process(Rst, Clk)

variable DUMMY1       : std_logic_vector(4 downto 0); -- screen base address, bits 13..9 (CR5 7-4 & CR2 7)
variable Q_Ram        : std_logic_vector(7 downto 0); -- pattern byte of the current character
variable DUMMY2       : std_logic_vector(13 downto 0);-- screen code x 8 (or x 16 in 8x16)
variable DUMMY3       : std_logic_vector(13 downto 0);-- character generator base (CR5 3-0 x 1024)
variable Address      : unsigned(13 downto 0);        -- next VIC address
variable Sub          : integer range 0 to 2;         -- VGA pixel inside the VIC pixel (0..2)

begin
  -- 50 MHz clock, 25 MHz enable (Clk25_En)
  if Rising_edge(Clk) then
    if (Clk25_En=ACTIF) then
      if(Rst=ACTIF) then
        ToggleRow  <= INACTIF;
        EndDisp    <= INACTIF;
        Border     <= INACTIF;
        Row        <= (others=>'0');
        Col_Start  <= (others=>'0');
        QColor     <= (others=>'0');
        Cell       <= (others=>'0');
        RowCounter <= (others=>'0');
        Col        <= (others=>'0');  -- 0 at the start of the line
        Pointer    <= 24;
        DUMMY1     := (others=>'0');
        DUMMY2     := (others=>'0');
        Q_Ram      := (others=>'0');
        Address    := (others=>'0');
      --
      else
        DUMMY1 := Video_Addr_13_10 & Video_Addr_9;
        DUMMY3 := Char_Addr_13_10 & "0000000000";

        -- Character size: 0 = 8x8, 1 = 8x16 (8 pixels wide, 16 high;
        -- each character then uses 16 bytes in memory)
        if(Char_8x16=INACTIF) then
          DUMMY2 := "000" & Q_Mem_i & "000";
        -- 8x16
        else
          DUMMY2 := "00" & Q_Mem_i & "0000";
        end if;

        -- If Nb_Rows = 0 or Nb_Columns = 0, nothing is displayed
        if(Nb_Rows=0 or Nb_Columns=0) then
          Null;
        -- Wait for the first raster line of the screen before starting
        -- to display it. The last raster line (260) always goes to the clear
        -- branch below: with Y_Origin = 0, Raster >= Y_Origin is always true
        -- and EndDisp would never be cleared (empty screen)
        elsif(Raster>=Y_Origin and Raster/=260) then
          -- Pixels state
          case State is
            -- First character of the line: screen address (code + color)
            when 0      => Address := (unsigned(DUMMY1) & "000000000") + Cell;
            -- First character of the line: pattern address, color captured
            when 1      => Address := unsigned(DUMMY2) + unsigned(DUMMY3) + ("0000000000"&Row);
                           QColor  <= Q_Color_i;
                           Pointer <= 0;
            -- Pattern byte read: start of a new character on the screen
            when 2      => Q_Ram := Q_Mem_i;
                           Pixel <= 7;     -- new pattern: starts with pixel 7 (left pixel)
                           Sub   := 0;
                           -- Line finish ? All the columns are done, or the
                           -- visible part of the VGA line is over: state 6
                           -- must be reached before the end of the hsync
                           if(ColOccurs=ACTIF or (h_Count>=H_VIDEO and h_Count<H_VIDEO+H_HORIZ_SYNC)) then
                             Border  <= INACTIF;
                             Pointer <= 25;
                           --
                           else
                             -- Next cell and next column, once per character
                             Cell  <= Cell + 1;
                             Col   <= Col + 1;
                             Border  <= ACTIF;
                             Pointer <= 1;
                           end if;

            -- Next character: screen address (code + color)
            when 3      => Address := (unsigned(DUMMY1) & "000000000") + Cell;
                           Pointer <= 23;
            -- Next character: pattern address, color captured
            when 4      => Address := unsigned(DUMMY2) + unsigned(DUMMY3) + ("0000000000"&Row);
                           QColor  <= Q_Color_i;
                           Pointer <= 0;
            -- Wait for the first character of the next line (border displayed)
            when 5      => Border <= INACTIF;
            -- Row and Col management
            when 6      =>
              -- End of display
              if(EndOfDisplaying=ACTIF) then
                EndDisp <= ACTIF;

              -- Wait horizontal Sync
              elsif(h_sync_n0=INACTIF) then
                -- Only one execution per VGA line (Pointer <= 24 in all cases)
                ToggleRow <= not ToggleRow;
                Col       <= (others=>'0');
                Pointer   <= 24;
                -- End of the last pixel line of the character: next character row
                if(RowOccurs=ACTIF) then
                  Row        <= (others=>'0');
                  -- 1st cell of the next row. Computed from Col_Start, not from
                  -- Cell: Cell is too small when the line was cut on the right
                  Col_Start  <= Col_Start + Nb_Columns;
                  Cell       <= Col_Start + Nb_Columns;
                  RowCounter <= RowCounter + 1;
                  -- Last character row -> stop at once, otherwise the
                  -- 1st pixel line of the next row would be displayed
                  if(RowCounter+1=Nb_Rows or RowCounter+1=54) then
                    EndDisp <= ACTIF;
                  end if;
                -- Same character row: the same cells are read again
                else
                  if(ToggleRow=ACTIF) then      -- 2nd VGA line of the raster line
                    Row <= Row + 1;
                  end if;
                  Cell <= Col_Start;
                end if;
              end if;
            -- Pointer increment (pixels of the character being displayed)
            when others => Pointer <= Pointer + 1;
          end case;
          --  1 VIC pixel = 3 VGA pixels (3 ticks at 25 MHz).
          -- Pixel goes from 7 down to 0, one step every 3 ticks; it is
          -- reloaded with 7 by state 2 at each new character.
          if (State/=2) then
            --
            if (Sub=2) then
              Sub := 0;
              --
              if (Pixel/=0) then
                Pixel <= Pixel - 1;
              end if;
            --
            else
              Sub := Sub + 1;
            end if;
          end if;
        -- Clear: above the screen (Raster < Y_Origin)
        else
          ToggleRow  <= INACTIF;
          EndDisp    <= INACTIF;
          Border     <= INACTIF;
          Row        <= (others=>'0');
          Cell       <= (others=>'0');
          Col_Start  <= (others=>'0');
          RowCounter <= (others=>'0');
          Col        <= (others=>'0');  -- 0 at the start of the line
          Pointer    <= 24;
        end if;
      end if;
      -- The pattern byte is delayed by one 25 MHz tick
      QCharacter <= Q_Ram;
      -- The color is delayed by one tick too, so that it changes together
      -- with QCharacter and Pixel. QColor is loaded in state 4 (Pointer = 23)
      -- while the last pixel of the current character is still displayed;
      -- used directly, it would give the color of the next character to the
      -- last VGA pixel of the current one. QColor cannot be captured later
      -- (in state 2): A_Mem then holds the pattern address, and the color
      -- RAM, addressed by the same bits 9..0, returns an unrelated value.
      QColor_D   <= QColor;
      A_Mem      <= std_logic_vector(Address);
    end if;
  end if;
end process;

-- End of the line: all the columns are displayed (32 = upper limit)
ColOccurs <= ACTIF when(Col=Nb_Columns or Col=32) else
             INACTIF;

-- End of character row: last pixel line of the character (7, or 15 in 8x16),
-- on the 2nd VGA line of the raster line
RowOccurs <= ACTIF when(((Row=7 and Char_8x16=INACTIF) or (Row=15 and Char_8x16=ACTIF)) and ToggleRow=ACTIF) else
             INACTIF;

 -- End of display
 EndOfDisplaying <= ACTIF when(RowCounter=54) else -- upper limit
                    ACTIF when(RowCounter=Nb_Rows) else -- number of rows (CR3 bits 6-1)
                    INACTIF;

-- Pixel state (see the sequencer description above)
State <= 5 when(EndDisp=ACTIF)      else -- end of display: idle
         0 when(h_Count=X_Origin-1) else -- first character: screen address
         1 when(h_Count=X_Origin)   else -- first character: pattern address
         2 when(Pointer=0)          else -- pattern loaded, start of a character
         3 when(Pointer=22)         else -- next character: screen address
         4 when(Pointer=23)         else -- next character: pattern address
         5 when(Pointer=24)         else -- wait for the first character of the line
         6 when(Pointer=25)         else -- Row/Col management
         7;                              -- pixels of the character: Pointer + 1

 -- Computes X_Origin and Y_Origin, where the display starts
 process(Screen_X_Origin)
 variable A : integer range 0 to 1023;
 begin
   -- Screen_X_Origin x 4 (one CR0 step = 4 VIC pixels)
   A := to_integer((Screen_X_Origin&"00"));
   -- A x 3 (one VIC pixel = 3 VGA pixels), so Screen_X_Origin x 12,
   -- plus 787, the h_Count of the left-most position (Screen_X_Origin = 0),
   -- just after the VIC line start (h_Count_Max-13 = 786)
   -- With the fetch pipeline (state 1 at X_Origin, pattern loaded at
   -- X_Origin + 1, displayed from X_Origin + 2) the first VIC pixel of the
   -- screen is at h_Count = X_Origin + 2 on the VGA output: for CR0 = 5,
   -- X_Origin = 47 and the screen starts at x = 49.
   A := A + A + A + 787;
   -- Wraps around past the last horizontal pixel (799)
   if(A>h_Count_Max) then
     A:= A - (h_Count_Max+1);
   end if;

   X_Origin <= A;
 end process;

 -- Screen_Y_Origin x 2 (CR1 counts in steps of 2 raster lines)
 Y_Origin <= Screen_Y_Origin&'0';

-----------------------------------
--       Write registers         --
-----------------------------------
-- RW_n = '0' (nACTIF) during a CPU write in $9000-$900F (from the address
-- decoder): the register selected by A_Register_i takes Q_Register_i.
process(Clk)
begin
  if rising_edge(Clk) then
    if (Rst=ACTIF) then
      Regs <= (others => (others => '0'));
    -- Write
    elsif (RW_n=nACTIF) then
      Regs(to_integer(unsigned(A_Register_i))) <= Q_Register_i;
    end if;
  end if;
end process;


-----------------------------------
--       Read registers          --
-----------------------------------
-- Combinational read. CR3 bit 7 and CR4 give the raster counter; the light
-- pen and paddle registers (CR6..CR9) are not emulated and read $FF.
process(A_Register_i, Regs, Raster, Interlace, Screen_X_Origin, Screen_Y_Origin, Nb_Columns,
        Nb_Rows, Char_8x16, Video_Addr_13_10, Char_Addr_13_10, Bass_On, Bass_Freq, Alto_On,
        Alto_Freq, Soprano_On, Soprano_Freq, Noise_On, Noise_Freq, Aux_Color, Volume,
        Background_Color, Normal_Video, Border_Color, Video_Addr_9)
begin
  case to_integer(unsigned(A_Register_i)) is
    when 0      => Q_Register_o <= Interlace & std_logic_vector(Screen_X_Origin);
    when 1      => Q_Register_o <= std_logic_vector(Screen_Y_Origin);
    when 2      => Q_Register_o <= Video_Addr_9 & std_logic_vector(Nb_Columns);
    when 3      => Q_Register_o <= std_logic(Raster(0)) & std_logic_vector(Nb_Rows) & Char_8x16;
    when 4      => Q_Register_o <= std_logic_vector(Raster(8 downto 1));
    when 5      => Q_Register_o <= Video_Addr_13_10 & Char_Addr_13_10;
    when 6 to 9 => Q_Register_o <= (others=>'1');
    when 10     => Q_Register_o <= Bass_On & std_logic_vector(Bass_Freq);
    when 11     => Q_Register_o <= Alto_On & std_logic_vector(Alto_Freq);
    when 12     => Q_Register_o <= Soprano_On & std_logic_vector(Soprano_Freq);
    when 13     => Q_Register_o <= Noise_On & std_logic_vector(Noise_Freq);
    when 14     => Q_Register_o <= Aux_Color & std_logic_vector(Volume);
    when others => Q_Register_o <= Background_Color & Normal_Video & Border_Color;
  end case;
end process;

-- Register fields. The commented lines are fixed values, used for tests
-- CR0 $9000
Interlace        <= Regs(0)(7);
Screen_X_Origin  <= unsigned(Regs(0)(6 downto 0));

-- CR1 $9001
Screen_Y_Origin  <= unsigned(Regs(1));

-- CR2 $9002
Video_Addr_9     <= Regs(2)(7);
Nb_Columns       <= unsigned(Regs(2)(6 downto 0));

-- CR3 $9003 (bit 7 = raster bit 0, read only)
Nb_Rows          <= unsigned(Regs(3)(6 downto 1));
Char_8x16        <= Regs(3)(0);

-- CR5 $9005
Video_Addr_13_10 <= Regs(5)(7 downto 4);
Char_Addr_13_10  <= Regs(5)(3 downto 0);

-- CRA..CRD $900A-$900D (sound)
Bass_On          <= Regs(10)(7);
Bass_Freq        <= unsigned(Regs(10)(6 downto 0));
Alto_On          <= Regs(11)(7);
Alto_Freq        <= unsigned(Regs(11)(6 downto 0));
Soprano_On       <= Regs(12)(7);
Soprano_Freq     <= unsigned(Regs(12)(6 downto 0));
Noise_On         <= Regs(13)(7);
Noise_Freq       <= unsigned(Regs(13)(6 downto 0));

-- CRE $900E
Aux_Color        <= Regs(14)(7 downto 4);
Volume           <= unsigned(Regs(14)(3 downto 0));

-- CRF $900F
Background_Color <= Regs(15)(7 downto 4);
Normal_Video     <= Regs(15)(3);
Border_Color     <= Regs(15)(2 downto 0);

-- Sound registers sent to VIC_Sound
Reg_900A         <= Bass_On&std_logic_vector(Bass_Freq); 
Reg_900B         <= Alto_On&std_logic_vector(Alto_Freq);
Reg_900C         <= Soprano_On&std_logic_vector(Soprano_Freq);
Reg_900D         <= Noise_On&std_logic_vector(Noise_Freq); 
Reg_900E         <= x"0"&std_logic_vector(Volume);

-- VGA syncs, active low: hsync on h_Count 656..751, vsync on v_Count 490..491
h_sync_n0 <= INACTIF when(h_Count>=H_VIDEO+H_FRONT_PORCH and h_Count<H_VIDEO+H_HORIZ_SYNC) else
             ACTIF;

v_sync_n0 <= INACTIF when(v_Count>=V_VIDEO+V_FRONT_PORCH and v_Count<V_VIDEO+V_HORIZ_SYNC) else
             ACTIF;

--------------------------------------------------------------------------------
--                        VIDEO OUTPUT AND SYNC REGISTERS                     --
--------------------------------------------------------------------------------
-- One clocked process, on the 25 MHz enable, computes the color of the
-- current pixel and loads it into the output registers together with the
-- two syncs. Video and syncs are therefore loaded on the same Clk edge,
-- from the same h_Count / v_Count: they have exactly the same delay (one
-- 25 MHz tick = 2 clocks at 50 MHz) by construction, and every VGA pin is
-- driven directly by a flip-flop (no combinational glitch on the outputs).
--
-- The color is computed with variables: they are always written before
-- being read, so they are only wires (combinational logic); the only
-- flip-flops are h_sync_n, v_sync_n, red, green and blue. Every branch must
-- write Color_Palette, otherwise it would keep its previous value and
-- become a hidden register.
--
-- Color of the pixel: the color index (0..15) is chosen, then VIC_PALETTE
-- gives the 12-bit value sent to the VGA:
--   * VGA blanking (h >= 640 or v >= 480) : black
--   * border (outside the character area) : Border_Color (CRF bits 2-0)
--   * character, high resolution (color RAM bit 3 = 0):
--       QCharacter(Pixel) = Normal_Video : character color (color RAM 2-0)
--       otherwise                        : Background_Color (CRF bits 7-4)
--     (Normal_Video = 0 swaps them: reverse video)
--   * character, multicolor (color RAM bit 3 = 1): the pattern is read as
--     4 pairs of bits, one pair = one pixel 2 VIC pixels wide; the VALUE of
--     the pair selects the color:
--       "00" background, "01" border, "10" character color, "11" auxiliary
--       (Aux_Color, CRE bits 7-4)
-- QCharacter(Pixel) is the pixel shown: bit 7 = left pixel of the character.
-- QColor_D is used (and not QColor) to stay aligned with QCharacter.
--------------------------------------------------------------------------------
process(Clk)
variable Pair          : std_logic_vector(1 downto 0);  -- multicolor: bit pair of the current pixel
variable Color_Palette : std_logic_vector(11 downto 0);  -- 12-bit color of the current pixel
variable Color_Index   : integer range 0 to 15;          -- VIC color of the current pixel
begin
  if rising_edge(Clk) then
    if (Clk25_En=ACTIF) then
      -- Black during the VGA blanking (h >= 640 or v >= 480)
      if(h_Count>=H_VIDEO or v_Count>=V_VIDEO) then 
        Color_Palette := (others=>'0');
        Color_Index   := 0;
      -- Border displaying
      elsif(Border=INACTIF) then
        Color_Index   := To_integer(unsigned(Border_Color));
        Color_Palette := VIC_PALETTE(Color_Index);
      -- Character color
      else
        -- HI-RES mode
        if(QColor_D(3)=INACTIF) then
          --
          if(QCharacter(Pixel)=Normal_Video) then
            Color_Index   := To_integer(unsigned(QColor_D(2 downto 0)));
            Color_Palette := VIC_PALETTE(Color_Index);    
          --
          else
            Color_Index   := To_integer(unsigned(Background_Color));
            Color_Palette := VIC_PALETTE(Color_Index);
          end if;
        -- Multicolor mode
        else
          -- Bit pair of the current pixel (pixels 7-6 -> bits 7-6, etc.)
          case Pixel is
            when 7|6 =>    Pair := QCharacter(7 downto 6);
            when 5|4 =>    Pair := QCharacter(5 downto 4);
            when 3|2 =>    Pair := QCharacter(3 downto 2);
            when others => Pair := QCharacter(1 downto 0);
          end case;
          -- The value of the pair selects the color
          case Pair is
            -- Background color (CRF)
            when "00" =>   Color_Index := To_integer(unsigned(Background_Color));
            -- Exterior border color (CRF)
            when "01" =>   Color_Index := To_integer(unsigned(Border_Color));
            -- Foreground color (Color RAM)
            when "10" =>   Color_Index := To_integer(unsigned(QColor_D(2 downto 0)));
            -- Auxiliary color (CRE)
            when others => Color_Index := To_integer(unsigned(Aux_Color));
          end case; 
          Color_Palette := VIC_PALETTE(Color_Index);
        end if;
      end if;
      -- Output registers: syncs and video loaded on the same edge
      h_sync_n <= h_sync_n0;
      v_sync_n <= v_sync_n0;
      red      <= Color_Palette(11 downto 8);
      green    <= Color_Palette(7 downto 4);
      blue     <= Color_Palette(3 downto 0);
    end if;
  end if;
end process;

end Behavioral;

