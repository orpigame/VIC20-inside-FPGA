--------------------------------------------------------------------------------
-- Author: Denis Laurens 
--
-- Create Date:    18:15:56 25/01/11
-- Design Name:    
-- Module Name:    Define - Behavioral
-- Project Name:   
-- Target Device:  XC7A15T
-- Tool versions:  
-- Description:
--   Common package: logic level constants used by all the modules.
--   ACTIF / INACTIF   : active-high signals ('1' = active)
--   nACTIF / nINACTIF : active-low signals  ('0' = active)
--
-- Dependencies:    
-- 
-- Revision:       1.0
-- Revision 0.01 - File Created
--------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.STD_LOGIC_ARITH.ALL;
use IEEE.STD_LOGIC_UNSIGNED.ALL;

PACKAGE DEFINE IS

-- Active-high signals
constant ACTIF    : std_logic := '1';
constant INACTIF  : std_logic := '0';

-- Active-low signals
constant nACTIF   : std_logic := '0';
constant nINACTIF : std_logic := '1';

-- FPGA base frequency in hertz
constant MEGAHERTZ      : integer := 1000000;
constant FREQUENCE_BASE : integer := 50*MEGAHERTZ;

-- Serial transmission rates
constant Debit_115200bits : integer :=(FREQUENCE_BASE/(8*115200))-1; -- 115200 baud
constant Debit_57600bits  : integer :=(FREQUENCE_BASE/(8*57600))-1;  -- 57600 baud
constant Debit_19200bits  : integer :=(FREQUENCE_BASE/(8*19200))-1;  -- 19200 baud
constant Debit_9600bits   : integer :=(FREQUENCE_BASE/(8*9600))-1;   -- 9600 baud

-- Timing for the IDLE mode of the PS2_Keyboard module
constant PS2_Freq         : integer := 10000; -- At 10Khz, the listening time is 100us.
constant PS2_TimeOut      : integer :=(FREQUENCE_BASE/PS2_Freq)-1;

end DEFINE;
