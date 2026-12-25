----------------------------------------------------------------------------------
-- Module Name: ColorRAM - RTL
-- Target Devices: XC7A35T
--
-- Description:
--   VIC-20 color RAM (equivalent of the 2114, 1K x 4), inferred as a true
--   dual-port Block RAM.
--
--   Port A : CPU   (read / write), area $9400-$97FF
--            AddrA = CPU A9..A0, WeA = CPU write in $9400-$97FF
--            On a read, the address decoder returns "0000" & DoA (bits 7-4
--            are undefined on the real machine).
--   Port B : VIC   (read only)
--            AddrB = A9..A0 of the VIC address of the screen code: the color
--            is read at the same time as the code (bits D8-D11 of the VIC bus).
--            Screen at $1E00 (VA9 = 1) -> color at $9600
--            Screen at $1000 (VA9 = 0) -> color at $9400
--
--   The initial content does not matter: the KERNAL fills the color RAM
--   when it clears the screen.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ColorRAM is
  port ( ClkA  : in  std_logic;                      -- Port A : CPU
         WeA   : in  std_logic;
         AddrA : in  std_logic_vector(9 downto 0);   -- A9..A0 ($9400 + AddrA)
         DiA   : in  std_logic_vector(3 downto 0);
         DoA   : out std_logic_vector(3 downto 0);
         ClkB  : in  std_logic;                      -- Port B : VIC (read only)
         AddrB : in  std_logic_vector(9 downto 0);
         DoB   : out std_logic_vector(3 downto 0)
       );
end ColorRAM;

architecture RTL of ColorRAM is

type mem_t is array (0 to 1023) of std_logic_vector(3 downto 0);

signal mem : mem_t := (others => x"0");

begin

-- Port A : CPU
process(ClkA)
begin
  if rising_edge(ClkA) then
    if WeA = '1' then
      mem(to_integer(unsigned(AddrA))) <= DiA;
    end if;
    DoA <= mem(to_integer(unsigned(AddrA)));
  end if;
end process;

-- Port B : VIC (read only)
process(ClkB)
begin
  if rising_edge(ClkB) then
    DoB <= mem(to_integer(unsigned(AddrB)));
  end if;
end process;

end RTL;
