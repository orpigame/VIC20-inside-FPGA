--------------------------------------------------------------------------------
-- Function: test bench of the whole VIC-20 (Top_Level). Generates the 100 MHz
--   board clock and a short reset, then lets the CPU boot the KERNAL.
--   Generic SIM_NO_EXPANSION, chosen HERE (it is passed to Top_Level, whose
--   own default value is FALSE and is only used for synthesis):
--     FALSE: 32 KB VIC-20, as on the board. With the CPU at 1 MHz the KERNAL
--            writes the VIC registers at about 2350 ms, READY. at about
--            2402 ms (screen at $1000, color RAM at $9400).
--     TRUE : the expansion RAM is hidden, the KERNAL boots as an unexpanded
--            VIC-20: READY. at about 0.55 s (screen at $1E00, color RAM
--            at $9600).
--   It can also be set without editing this file, in Vivado:
--     Settings > Simulation > Elaboration > xsim.elaborate.xelab.more_options
--       -generic_top "SIM_NO_EXPANSION=true"
--   (Tcl: set_property generic {SIM_NO_EXPANSION=true} [get_filesets sim_1])
--------------------------------------------------------------------------------
-- Vhdl test bench created from schematic C:\Alice32K\Top_Level.sch - Sun Aug 09 16:41:26 2015
--
-- Notes: 
-- 1) This testbench template has been automatically generated using types
-- std_logic and std_logic_vector for the ports of the unit under test.
-- Xilinx recommends that these types always be used for the top-level
-- I/O of a design in order to guarantee that the testbench will bind
-- correctly to the timing (post-route) simulation model.
-- 2) To use this template as your testbench, change the filename to any
-- name of your choice with the extension .vhd, and use the "Source->Add"
-- menu in Project Navigator to import the testbench. Then
-- edit the user defined section below, adding code to generate the 
-- stimulus for your design.
--
LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
LIBRARY UNISIM;
USE UNISIM.Vcomponents.ALL;

ENTITY Top_Level_tb IS
   GENERIC( SIM_NO_EXPANSION : boolean := true );  -- see the header
END Top_Level_tb;
ARCHITECTURE behavioral OF Top_Level_tb IS 

   COMPONENT Top_Level is
   GENERIC( SIM_NO_EXPANSION : boolean := false );
   PORT(  Clk	      : IN  STD_LOGIC;
          Reset   	  : IN  STD_LOGIC; 
          Ps2_Clk	  : IN  STD_LOGIC; 
          Ps2_Data	  : IN  STD_LOGIC; 
          RX          : in  std_logic; 
          Tone        : out std_logic; 
          TX          : out std_logic; 
          VGA_HSYNC_n : OUT STD_LOGIC; 
          VGA_VSYNC_n : OUT STD_LOGIC; 
          rgb         : OUT std_logic_vector(11 downto 0)
          ); 
   END COMPONENT;

   SIGNAL Reset    	  : STD_LOGIC;
   SIGNAL Ps2_Clk 	  : STD_LOGIC;
   SIGNAL Ps2_Data    : STD_LOGIC;
   SIGNAL TONE   	  : STD_LOGIC;
   SIGNAL VGA_HSYNC_n : STD_LOGIC;
   SIGNAL VGA_VSYNC_n : STD_LOGIC;
   SIGNAL Clk         : STD_LOGIC;
   signal TX          : STD_LOGIC;
   signal RX          : STD_LOGIC;
   SIGNAL rgb         : std_logic_vector(11 downto 0);
   
   constant Clock_period : time := 10ns;

BEGIN

   UUT: Top_Level
     -- Value chosen by the generic of this test bench (see the header)
     GENERIC MAP( SIM_NO_EXPANSION => SIM_NO_EXPANSION )
     PORT MAP(
		Reset       => Reset, 
		Ps2_Clk     => Ps2_Clk, 
		Ps2_Data    => Ps2_Data, 
		TONE        => TONE, 
		VGA_HSYNC_n => VGA_HSYNC_n, 
		VGA_VSYNC_n => VGA_VSYNC_n, 
		rgb         => rgb,
		Clk         => Clk,
		TX          => TX,
		RX          => RX
   );

   
   	Clock_process :process
	begin
	  Clk <= '0';
	  wait for Clock_period/2;
	  Clk <= '1';
	  wait for Clock_period/2;
	end process;

-- *** Test Bench - User Defined Section ***
   tb : PROCESS
   BEGIN
	   Reset <= '1';
  
	   wait for 40 ns;
	   Reset <= '0';

      WAIT; -- will wait forever
   END PROCESS;
-- *** End Test Bench - User Defined Section ***

END;
