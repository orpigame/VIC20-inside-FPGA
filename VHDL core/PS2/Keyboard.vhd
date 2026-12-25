----------------------------------------------------------------------------------
-- Author: Denis Laurens  
-- 
-- Create Date: 11.05.2025 12:23:47
-- Design Name: 
-- Module Name: Keyboard - Behavioral
-- Project Name: 
-- Target Devices: XC7A35T
-- Tool Versions: 
-- Description: 
--   PS/2 AZERTY keyboard seen as the keyboard and the joystick of the VIC-20.
--   It connects two modules:
--   * ps2_Interface   : receives the scan codes of the PS/2 keyboard.
--   * KeyboardDecoder : keeps the pressed keys and answers to the scan of the matrix,
--                       done by VIA 2 in one direction (Col -> Row) or in the other
--                       (Row_Sel -> Col_Out). It also gives RESTORE and the joystick.
-- 
-- Dependencies: ps2_Interface.vhd, KeyboardDecoder.vhd
-- 
-- Revision:
-- Revision 0.01 - File Created
-- Additional Comments:
-- 
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity Keyboard is
   port ( Rst_n    : in  std_logic;                    -- Synchronous reset, active low
          Clk      : in  std_logic;                    -- System clock, 50 MHz
          Ps2_clk  : in  std_logic;                    -- PS/2 clock
          Ps2_data : in  std_logic;                    -- PS/2 data
          Col      : in  std_logic_vector(7 downto 0); -- VIA 2 port B, 0 = column selected
          Row_Sel  : in  std_logic_vector(7 downto 0); -- VIA 2 port A, 0 = row driven low (reverse scan)
          Restore  : out std_logic;                    -- RESTORE key, 0 = pressed
          Joystick : out std_logic_vector(4 downto 0); -- 0 = pressed: fire, right, left, down, up
          Col_Out  : out std_logic_vector(7 downto 0); -- To VIA 2 port B, 0 = key pressed (reverse scan)
          Row      : out std_logic_vector(7 downto 0)  -- To VIA 2 port A, 0 = key pressed
        );
end Keyboard;

architecture BEHAVIORAL of Keyboard is
signal Ps2_New  : std_logic;
signal Ps2_Code : std_logic_vector(7 downto 0);

begin
   PS2_Int : entity work.ps2_Interface
      generic map (FREQUENCE_BASE => 50000000) -- System clock frequency in Hz
      port map (Rst_n        => Rst_n,
                clk          => Clk,
                ps2_clk      => Ps2_clk,
                ps2_data     => Ps2_data,
                ps2_code     => Ps2_Code,
                ps2_code_new => Ps2_New
                );
   
   KeyDecoder : entity work.KeyboardDecoder
      port map (Rst_n    => Rst_n,
                Clk      => Clk,
                Column   => Col,
                Restore  => Restore,
                ps2_code => Ps2_Code,
                ps2_new  => Ps2_New,
                Joystick => Joystick,
                Row_Sel  => Row_Sel,
                Col_Out  => Col_Out,
                Row      => Row
               );
end BEHAVIORAL;

