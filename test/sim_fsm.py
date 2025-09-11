import yaml
import logging
import os
import sys

logging.basicConfig(level=logging.INFO, format='%(levelname)s: %(message)s')

class SequencerFSM:
    """
    Python model of the Sequencer FSM for rapid simulation.
    Simulates FSM state transitions based on LUT data and internal task completions.
    """
    def __init__(self, fsm_config_path, lut_ram_config_path):
        if not os.path.exists(fsm_config_path):
            logging.error(f"FSM configuration file not found at {fsm_config_path}")
            sys.exit(1)
        if not os.path.exists(lut_ram_config_path):
            logging.error(f"LUT RAM data file not found at {lut_ram_config_path}")
            sys.exit(1)

        with open(fsm_config_path, 'r') as f:
            self.fsm_config = yaml.safe_load(f)
        with open(lut_ram_config_path, 'r') as f:
            self.lut_ram_config = yaml.safe_load(f)

        # State definitions
        self.state_encoding_map = {state['name']: int(state['encoding']) for state in self.fsm_config['states']}
        self.encoding_state_map = {int(state['encoding']): state['name'] for state in self.fsm_config['states']}
        self.state_width = self.fsm_config['state_encoding_width']

        # LUT RAM configuration
        self.param_fields = self.lut_ram_config['lut_ram_config']['param_fields']
        self.lut_entries = {int(entry['address']): entry for entry in self.lut_ram_config['lut_entries']}
        
        # Internal registers
        self.current_state_reg = self.state_encoding_map['RST']
        self.lut_addr_reg = 0
        self.next_addr_reg = 0
        self.active_repeat_count = 0
        self.data_length_reg = 0
        self.data_length_timer = 0
        self.sequence_done_reg = False
        self.current_eof_reg = False
        self.current_sof_reg = False
        
        # Control signals
        self.config_done_i = False
        self.exit_signal_i = False
        
        # Output signals
        self.panel_enable_o = False
        self.bias_enable_o = False
        self.flush_enable_o = False
        self.expose_enable_o = False
        self.readout_enable_o = False
        self.aed_enable_o = False
        
        # Simulation state
        self.sim_time = 0
        self.sequence_completion_count = 0
        
        # Initialize LUT RAM
        self.lut_ram = self._pack_lut_entries()
        
        # Current parameters
        self.current_params = {}
        
    def _pack_lut_entry(self, entry):
        """Pack LUT entry into a single value following the module's bit packing"""
        packed_value = 0
        
        # Pack next_address (8 bits) at [36:29]
        next_address = entry.get('next_address', (int(entry['address']) + 1) & 0xFF)
        packed_value |= (next_address << 29)
        
        # Pack sof (1 bit) at [28]
        packed_value |= (entry['sof'] << 28)
        
        # Pack eof (1 bit) at [27]
        packed_value |= (entry['eof'] << 27)
        
        # Pack data_length (16 bits) at [26:11]
        packed_value |= (entry['data_length'] << 11)
        
        # Pack repeat_count (8 bits) at [10:3]
        packed_value |= (entry['repeat_count'] << 3)
        
        # Pack next_state (3 bits) at [2:0]
        next_state_encoding = self.state_encoding_map[entry['next_state']]
        packed_value |= next_state_encoding
        
        return packed_value

    def _unpack_lut_data(self, packed_data):
        """Unpack LUT data into a dictionary of parameters"""
        unpacked = {}
        
        # Unpack next_address (8 bits) from [36:29]
        unpacked['next_address'] = (packed_data >> 29) & 0xFF
        
        # Unpack sof (1 bit) from [28]
        unpacked['sof'] = (packed_data >> 28) & 0x1
        
        # Unpack eof (1 bit) from [27]
        unpacked['eof'] = (packed_data >> 27) & 0x1
        
        # Unpack data_length (16 bits) from [26:11]
        unpacked['data_length'] = (packed_data >> 11) & 0xFFFF
        
        # Unpack repeat_count (8 bits) from [10:3]
        unpacked['repeat_count'] = (packed_data >> 3) & 0xFF
        
        # Unpack next_state (3 bits) from [2:0]
        next_state_encoding = packed_data & 0x7
        unpacked['next_state'] = self.encoding_state_map.get(next_state_encoding, "UNKNOWN")
        
        return unpacked

    def _pack_lut_entries(self):
        """Initialize LUT RAM with packed entries"""
        ram = {}
        for addr, entry in self.lut_entries.items():
            ram[addr] = self._pack_lut_entry(entry)
        return ram

    def _get_lut_data_at_addr(self, addr):
        """Get unpacked LUT data at specified address"""
        if addr not in self.lut_ram:
            return None
        return self._unpack_lut_data(self.lut_ram[addr])

    def _update_output_signals(self):
        """Update output signals based on current state"""
        self.panel_enable_o = (self.current_state_reg == self.state_encoding_map['PANEL_STABLE'])
        self.bias_enable_o = (self.current_state_reg == self.state_encoding_map['BACK_BIAS'])
        self.flush_enable_o = (self.current_state_reg == self.state_encoding_map['FLUSH'])
        self.expose_enable_o = (self.current_state_reg == self.state_encoding_map['EXPOSE_TIME'])
        self.readout_enable_o = (self.current_state_reg == self.state_encoding_map['READOUT'])
        self.aed_enable_o = (self.current_state_reg == self.state_encoding_map['AED_DETECT'])

    def step(self):
        """Execute one simulation step"""
        self.sim_time += 1
        
        # Store previous state for logging
        prev_state = self.current_state_reg
        prev_addr = self.lut_addr_reg
        
        # Get current LUT data
        self.current_params = self._get_lut_data_at_addr(self.lut_addr_reg)
        if not self.current_params:
            logging.error(f"Invalid LUT address: {self.lut_addr_reg}")
            return
            
        # State machine logic
        if self.current_state_reg == self.state_encoding_map['RST']:
            if not self.config_done_i:
                self.current_state_reg = self.state_encoding_map['RST']
            elif self.data_length_timer == 0:
                self.current_state_reg = self.state_encoding_map['IDLE']
                self.lut_addr_reg = 0  # Start from first command
                self.current_sof_reg = True
                
        elif self.current_state_reg == self.state_encoding_map['IDLE']:
            if self.exit_signal_i:
                self.next_addr_reg = (self.lut_addr_reg + 1) & 0xFF
                self.sequence_done_reg = True
                self.current_state_reg = self.state_encoding_map['RST']
            else:
                # Get next command parameters
                next_params = self._get_lut_data_at_addr(self.lut_addr_reg)
                if next_params:
                    self.current_state_reg = self.state_encoding_map[next_params['next_state']]
                    self.active_repeat_count = next_params['repeat_count']
                    self.data_length_reg = next_params['data_length']
                    self.data_length_timer = next_params['data_length']
                    self.current_eof_reg = next_params['eof']
                    self.current_sof_reg = next_params['sof']
                    self.next_addr_reg = next_params['next_address']
                    self.lut_addr_reg = self.next_addr_reg
                    
        else:  # Command states (PANEL_STABLE, BACK_BIAS, etc.)
            if self.data_length_timer > 0:
                self.data_length_timer -= 1
                
            if self.data_length_timer == 0:
                if self.active_repeat_count > 1:
                    self.active_repeat_count -= 1
                    self.data_length_timer = self.data_length_reg
                else:
                    self.current_state_reg = self.state_encoding_map['IDLE']
                    if self.current_eof_reg:
                        self.lut_addr_reg = 0  # Loop back to start
                        self.sequence_completion_count += 1
        
        # Update output signals
        self._update_output_signals()
        
        # Log state transition if changed
        if prev_state != self.current_state_reg or prev_addr != self.lut_addr_reg:
            logging.info(f"Time {self.sim_time}: State {self.encoding_state_map[prev_state]} -> {self.encoding_state_map[self.current_state_reg]}, "
                        f"Addr {prev_addr:02X} -> {self.lut_addr_reg:02X}, "
                        f"Timer {self.data_length_timer}, Repeat {self.active_repeat_count}")

    def get_display_info(self):
        """Get current state information for display"""
        return {
            'time': self.sim_time,
            'state': self.encoding_state_map[self.current_state_reg],
            'addr': f"{self.lut_addr_reg:02X}",
            'timer': self.data_length_timer,
            'repeat': self.active_repeat_count,
            'eof': self.current_eof_reg,
            'sof': self.current_sof_reg,
            'sequence_done': self.sequence_done_reg,
            'sequence_count': self.sequence_completion_count
        }

    def print_header(self):
        """Print simulation header"""
        print("\nTime | State        | Addr | Timer | Repeat | EOF | SOF | Done | Count")
        print("-----|-------------|------|-------|--------|-----|-----|------|------")

    def print_line(self, info):
        """Print current state information"""
        print(f"{info['time']:4d} | {info['state']:12s} | {info['addr']:4s} | "
              f"{info['timer']:5d} | {info['repeat']:6d} | {info['eof']:3d} | "
              f"{info['sof']:3d} | {info['sequence_done']:4d} | {info['sequence_count']:5d}")

    def generate_report(self):
        """Generate simulation report"""
        return f"""
Simulation Report:
-----------------
Total Simulation Time: {self.sim_time} cycles
Sequence Completions: {self.sequence_completion_count}
Final State: {self.encoding_state_map[self.current_state_reg]}
Final Address: 0x{self.lut_addr_reg:02X}
Sequence Done: {self.sequence_done_reg}
"""

def run_simulation(fsm_config_path, lut_ram_config_path, simulation_duration=5000):
    """Run FSM simulation"""
    fsm = SequencerFSM(fsm_config_path, lut_ram_config_path)
    print(f"\n--- Starting FSM Simulation ---")
    print("Initial State: RST")
    print("------------------------------------------------------------------")
    fsm.print_header()
    fsm.print_line(fsm.get_display_info())
    
    # Set config_done after a few cycles
    for _ in range(5):
        fsm.step()
    fsm.config_done_i = True
    
    # Run main simulation
    for _ in range(simulation_duration):
        fsm.step()
        if fsm.sim_time % 100 == 0:  # Print every 100 cycles
            fsm.print_line(fsm.get_display_info())
    
    # Print final state
    fsm.print_line(fsm.get_display_info())
    print(f"\n--- Simulation Complete ---")
    print(fsm.generate_report())

if __name__ == "__main__":
    FSM_CONFIG_PATH = "fsm_config.yaml"
    LUT_RAM_DATA_PATH = "fsm_lut_ram_data.yaml"
    run_simulation(FSM_CONFIG_PATH, LUT_RAM_DATA_PATH, simulation_duration=3000)
