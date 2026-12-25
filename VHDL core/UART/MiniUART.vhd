----------------------------------------------------------------------------------
-- Author: Denis Laurens 
-- 
-- Create Date: 03.11.2016 10:57:06
-- Design Name: 
-- Module Name: MiniUART - Behavioral
-- Project Name: 
-- Target Devices: XC7A15T
-- Tool Versions: 
-- Description:
--   Small UART, peripheral of the CPU. It only connects three modules:
--     * RxUnit         receives the characters of the RX line,
--     * TxUnit         sends the characters on the TX line,
--     * UARTControler  the four registers seen by the CPU.
--
--   Line format: 115200 baud, 1 start bit, 8 data bits (bit 0 first), 2 stop
--   bits, no parity. The rate is fixed by the generic maps below: there is no
--   baud rate generator, each unit counts the clocks of a bit by itself.
--
--   Registers ($9C00-$9C03 in the VIC-20, see AddressDecoder):
--     Addr 0  command         bit 0 = 1 unlocks the cartridge area (Cart_WE)
--                             bit 1 = 1 hides the expansion RAM (No_Exp)
--     Addr 1  status          bit 7 RDRF, bit 6 ORFE, bit 5 TDRE
--     Addr 2  receive data    read only, the read clears RDRF and ORFE
--     Addr 3  transmit data   write only, to be written when TDRE = 1
--
--   Cart_WE has no link with the serial line: it allows the CPU to write in
--   $A000-$BFFF, to load a cartridge. It is 0 after a reset (locked).
--
--   No_Exp has no link with it either: it makes an unexpanded VIC-20, for the
--   programs that need the screen at $1E00. It is 0 after a reset (all the RAM).
--
--   There is no FIFO: only the last character received is kept. The PC must
--   wait for the answer of the CPU (one acknowledge per byte) before it sends
--   the next one.
-- 
-- Dependencies: RxUnit.vhd, TxUnit.vhd, UARTControler.vhd
-- 
-- Revision:
-- Revision 0.01 - File Created
-- Additional Comments:
--   Everything runs on the rising edge of Clk (50 MHz), with a synchronous
--   reset. Cs, RW_n, Addr and Data_In come from the CPU and stay stable during
--   its whole cycle (49 or 50 clocks).
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
library UNISIM;
use UNISIM.Vcomponents.ALL;

entity MiniUART is
   port ( Rst_n    : in    std_logic;                     -- Synchronous reset, active low
          Clk      : in    std_logic;                     -- System clock (50 MHz)
          Cs       : in    std_logic;                     -- Chip select, active high, whole CPU cycle
          RW_n     : in    std_logic;                     -- 1 = CPU read, 0 = CPU write
          Rx       : in    std_logic;                     -- Serial line from the PC (asynchronous)
          Addr     : in    std_logic_vector(1 downto 0);  -- Register number
          Data_In  : in    std_logic_vector(7 downto 0);  -- Byte written by the CPU
          TX       : out   std_logic;                     -- Serial line to the PC, 1 when idle
          Cart_WE  : out   std_logic;                     -- 1 = cartridge area unlocked, 0 after reset
          No_Exp   : out   std_logic;                     -- 1 = expansion RAM hidden, 0 after reset
          Data_Out : out   std_logic_vector(7 downto 0)   -- Byte read by the CPU, 0 when not selected
         );
end MiniUART;

architecture BEHAVIORAL of MiniUART is
signal Load                   : std_logic;                    -- 1 clock: start of a transmission
signal ORFE                   : std_logic;                    -- 1 clock: character with a bad stop bit
signal RDRF                   : std_logic;                    -- 1 clock: character received
signal TDRE                   : std_logic;                    -- Level: 1 = transmitter ready
signal BaudRate               : std_logic_vector(1 downto 0); -- Command register: bit 0 = Cart_WE, bit 1 = No_Exp
signal QRx_In                 : std_logic_vector(7 downto 0); -- Character received
signal QTx_Out                : std_logic_vector(7 downto 0); -- Character to send
   
begin
   -- Receiver: RX line => character + RDRF pulse
   XLXI_10 : entity work.RxUnit
      generic map (FREQUENCE_BASE => 50000000,
                   BAUDRATE       => 115200)  
      port map (Rst_n => Rst_n,
                Clk   => Clk,
                RX    => Rx,
                ORFE  => ORFE,
                Qout  => QRx_In,
                RDRF => RDRF
               );
   
   -- Transmitter: character + Load pulse => TX line
   XLXI_12 : entity work.TxUnit
      generic map (FREQUENCE_BASE => 50000000,
                   BAUDRATE       => 115200)  
      port map (Rst_n => Rst_n,
                Clk   => Clk,
                Load  => Load,
                Qin   => QTx_Out,
                TDRE  => TDRE,
                TX    => TX
               );
   
   -- Registers seen by the CPU: keeps the flags until the CPU reads them
   XLXI_21 : entity work.UARTControler
      port map (Rst_n => Rst_n,
                Clk      => Clk,
                Addr     => Addr,
                Cs       => Cs,
                Data_In  => Data_In,
                ORFE     => ORFE,
                QRx_In   => QRx_In,
                RDRF     => RDRF,
                RW_n     => RW_n,
                TDRE     => TDRE,
                Baudrate => BaudRate,
                Data_Out => Data_Out,
                Load     => Load,
                QTx_Out  => QTx_Out
               );

-- Bit 0 of the command register: write enable of the cartridge area
Cart_WE <= BaudRate(0);

-- Bit 1 of the command register: hides the expansion RAM
No_Exp  <= BaudRate(1);   
end BEHAVIORAL;
