-- BRAMGenerator 1.2 (Denis Laurens (c)2018) 
--
-- Description:
--   Main RAM of the VIC-20: 32 KB at CPU $0000-$7FFF, true dual port.
--   Built from eight 36 Kb Block RAMs (BRAM_TDP_MACRO), each one storing one
--   bit of the byte (32K x 1), so that the 8 bits are read and written
--   together.
--   Port A : CPU (read / write, WEA = CPU write enable)
--   Port B : VIC (read only: screen matrix, user-defined characters)
--   Read latency: one clock cycle on both ports.
library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;
use ieee.numeric_std.all;

Library UNIMACRO;
use UNIMACRO.vcomponents.all;

entity RAM is
  port (
         CLKA  : in  std_logic;
         WEA   : in  std_logic_vector(0 downto 0);
         DIA   : in  std_logic_vector(7 downto 0);
         DOA   : out std_logic_vector(7 downto 0);
         ADDRA : in  std_logic_vector(14 downto 0);
         CLKB  : in  std_logic;
         WEB   : in  std_logic_vector(0 downto 0);
         DIB   : in  std_logic_vector(7 downto 0);
         DOB   : out std_logic_vector(7 downto 0);
         ADDRB : in  std_logic_vector(14 downto 0)
       );
end;

architecture RTL of RAM is


begin  


RAM0 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(0 downto 0),
                 DIB    => DIB(0 downto 0),
                 DOA    => DOA(0 downto 0),
                 DOB    => DOB(0 downto 0),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM1 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(1 downto 1),
                 DIB    => DIB(1 downto 1),
                 DOA    => DOA(1 downto 1),
                 DOB    => DOB(1 downto 1),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM2 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(2 downto 2),
                 DIB    => DIB(2 downto 2),
                 DOA    => DOA(2 downto 2),
                 DOB    => DOB(2 downto 2),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM3 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(3 downto 3),
                 DIB    => DIB(3 downto 3),
                 DOA    => DOA(3 downto 3),
                 DOB    => DOB(3 downto 3),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM4 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(4 downto 4),
                 DIB    => DIB(4 downto 4),
                 DOA    => DOA(4 downto 4),
                 DOB    => DOB(4 downto 4),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM5 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(5 downto 5),
                 DIB    => DIB(5 downto 5),
                 DOA    => DOA(5 downto 5),
                 DOB    => DOB(5 downto 5),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM6 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(6 downto 6),
                 DIB    => DIB(6 downto 6),
                 DOA    => DOA(6 downto 6),
                 DOB    => DOB(6 downto 6),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

RAM7 : BRAM_TDP_MACRO
      generic map (
        BRAM_SIZE     => "36Kb", -- Target BRAM, "18Kb" or "36Kb"
        DEVICE        => "7SERIES", -- Target Device: "VIRTEX5", "7SERIES", "VIRTEX6, "SPARTAN6"
        READ_WIDTH_A  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        READ_WIDTH_B  => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_A => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_WIDTH_B => 1,   -- Valid values are 1-72 (37-72 only valid when BRAM_SIZE="36Kb")
        WRITE_MODE_A  => "WRITE_FIRST", -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
        WRITE_MODE_B  => "WRITE_FIRST" -- "WRITE_FIRST", "READ_FIRST" or "NO_CHANGE"
      )
      port map ( DIA    => DIA(7 downto 7),
                 DIB    => DIB(7 downto 7),
                 DOA    => DOA(7 downto 7),
                 DOB    => DOB(7 downto 7),
                 RSTA   => '0',
                 RSTB   => '0',
                 REGCEA => '0',
                 REGCEB => '0',
                 ADDRA  => ADDRA,
                 ADDRB  => ADDRB,
                 CLKA   => CLKA,
                 CLKB   => CLKB,
                 ENA   => '1',
                 ENB   => '1',
                 WEA    => WEA,
                 WEB    => WEB
               );

end RTL;
