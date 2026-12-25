----------------------------------------------------------------------------------
-- Author: D Laurens
--
-- Create Date:    09:37:14 11/12/2026
-- Design Name:
-- Module Name:    Custom_6560 - Behavioral
-- Project Name:
-- Target Devices: XC7A35T
-- Tool versions:
-- Description:
--   VIC chip (MOS 6560, NTSC) of the VIC-20: video and sound.
--   This module only connects its two parts together:
--   * VDU       : video on a VGA 640x480@60 output, raster counter, the 16
--                 registers $9000-$900F, and the CPU cycle enable P01.
--   * VIC_Sound : three voices, noise and volume, on the Tone output.
--   The VDU holds the sound registers $900A-$900E and sends them to VIC_Sound.
--   P01 is used twice: as the CPU cycle enable (output) and as the time base of
--   the sound (Phi2_En).
--   Not emulated yet: interlace, light pen and paddles.
--
-- Dependencies: VDU.vhd, VIC_Sound.vhd, define.vhd
--
-- Revision:
-- Revision 0.01 - File Created
-- Revision 0.02 - Split into VDU (video) and VIC_Sound (sound)
-- Additional Comments:
--
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.define.all;

entity Custom_6560 is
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
           Tone          : out std_logic;                        -- sound output, for the buzzer
           red           : out std_logic_vector(3 downto 0);     -- VGA video, 4 bits per color
           green         : out std_logic_vector(3 downto 0);
           blue          : out std_logic_vector(3 downto 0);
           Q_Register_o  : out std_logic_vector(7 downto 0);     -- register read by the CPU
	       A_Mem         : out std_logic_vector(13 downto 0)     -- VIC address bus (16 KB)
         );
end Custom_6560;

architecture Behavioral of Custom_6560 is
-- CPU cycle enable: internal copy of P01, because an output cannot be read back
signal P01_Int  : std_logic;
-- Sound registers, from the VDU to VIC_Sound
signal Reg_900A : std_logic_vector(7 downto 0);  -- voice 1 (bass)
signal Reg_900B : std_logic_vector(7 downto 0);  -- voice 2 (alto)
signal Reg_900C : std_logic_vector(7 downto 0);  -- voice 3 (soprano)
signal Reg_900D : std_logic_vector(7 downto 0);  -- noise
signal Reg_900E : std_logic_vector(7 downto 0);  -- volume (bits 3-0)

begin

   -- Video part: VGA output, registers and CPU cycle enable
   VDU_6560 : entity work.VDU
     Port map (Clk           => Clk,
               P01           => P01_Int,
               Rst           => Rst,
               RW_n          => RW_n,
               Q_Color_i     => Q_Color_i,
               A_Register_i  => A_Register_i,
               Q_Mem_i       => Q_Mem_i,
               Q_Register_i  => Q_Register_i,
               Q_Register_o  => Q_Register_o,
	           A_Mem         => A_Mem,
	           Reg_900A      => Reg_900A,
               Reg_900B      => Reg_900B,
               Reg_900C      => Reg_900C,
               Reg_900D      => Reg_900D,
               Reg_900E      => Reg_900E,
               h_sync_n      => h_sync_n, 
               v_sync_n      => v_sync_n,
               red           => red,
               green         => green,
               blue          => blue
              );
              
   -- Sound part. Level and Sample are only useful in simulation
   Sound : entity work.VIC_Sound 
     port map ( Clk      => Clk,      -- system clock (50 MHz)
                Rst      => Rst,
                Phi2_En  => P01_Int,  -- one pulse per CPU cycle
                Reg_900A => Reg_900A,
                Reg_900B => Reg_900B,
                Reg_900C => Reg_900C,
                Reg_900D => Reg_900D,
                Reg_900E => Reg_900E,
                Level    => OPEN,
                Sample   => OPEN,
                Tone     => Tone
              );
 
-- CPU cycle enable, sent to the CPU clock gate in Top_Level
P01 <= P01_Int;
end Behavioral;

