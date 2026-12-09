/* verilator lint_off BLKANDNBLK */
module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);
    // --------------------------------------------------------------------
    // Glitch filter for async inputs (ignore pulses ≤4 clk cycles)
    // --------------------------------------------------------------------
    localparam FILTER_CNT_MAX = 3'd4; // need 5 stable cycles

    logic scl_filt, sda_filt;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            sda_filt <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            // SCL filter
            if (scl == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                if (scl_cnt == FILTER_CNT_MAX) begin
                    scl_filt <= scl;
                    scl_cnt  <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 1;
                end
            end
            // SDA filter
            if (sda_i == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                if (sda_cnt == FILTER_CNT_MAX) begin
                    sda_filt <= sda_i;
                    sda_cnt  <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Edge detection on filtered signals
    // --------------------------------------------------------------------
    logic scl_filt_d, sda_filt_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    logic scl_rise; assign scl_rise = (scl_filt_d == 1'b0 && scl_filt == 1'b1);
    logic scl_fall; assign scl_fall = (scl_filt_d == 1'b1 && scl_filt == 1'b0);
    logic start_cond; assign start_cond = (scl_filt == 1'b1 && sda_filt_d == 1'b1 && sda_filt == 1'b0);
    logic stop_cond; assign stop_cond = (scl_filt == 1'b1 && sda_filt_d == 1'b0 && sda_filt == 1'b1);

    // --------------------------------------------------------------------
    // Internal state and registers
    // --------------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_RECEIVE,
        ST_TRANSMIT,
        ST_WAIT_ACK,
        ST_IGNORE
    } state_t;

    typedef enum logic [1:0] {
        BT_ADDR,
        BT_PTR,
        BT_DATA
    } byte_type_t;

    localparam [6:0] DEV_ADDR = 7'h3C;

    state_t        state;
    byte_type_t    last_byte_type;
    logic [1:0]    recv_type;           // 0=addr,1=ptr,2=data
    logic [7:0]    rx_shift;
    logic [7:0]    tx_shift;
    logic [2:0]    bit_cnt;             // 0‑7 inside a byte
    logic          rw;                  // direction from address (0=write,1=read)
    logic [7:0]    ptr;                 // register pointer
    logic          ack_pending;         // generate ACK on next SCL low

    // --------------------------------------------------------------------
    // Register file (0‑3) – read/write
    // --------------------------------------------------------------------
    logic [7:0] reg_mem [0:3];

    // --------------------------------------------------------------------
    // Function to read a byte from the address space
    // --------------------------------------------------------------------
    function automatic logic [7:0] read_byte(input logic [7:0] address);
        logic [7:0] data;
        begin
            if (address <= 8'd3) begin
                data = reg_mem[address[1:0]];
            end else if (address >= 8'd4 && address <= 8'd7) begin
                case (address[1:0])
                    2'd0: data = reg4_i;
                    2'd1: data = reg5_i;
                    2'd2: data = reg6_i;
                    2'd3: data = reg7_i;
                    default: data = 8'h00;
                endcase
            end else begin
                data = 8'h00;
            end
            return data;
        end
    endfunction

    // --------------------------------------------------------------------
    // Main state machine (synchronous to clk)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_o          <= 1'b1;
            state          <= ST_IDLE;
            recv_type      <= 2'd0;
            bit_cnt        <= 3'd0;
            rx_shift       <= 8'h00;
            tx_shift       <= 8'h00;
            rw             <= 1'b0;
            ptr            <= 8'h00;
            ack_pending    <= 1'b0;
            last_byte_type <= BT_ADDR;
        end else begin
            // default release the line
            sda_o <= 1'b1;

            // START restarts a new transaction
            if (start_cond) begin
                state     <= ST_RECEIVE;
                recv_type <= 2'd0;          // expect address byte
                bit_cnt   <= 3'd0;
                ack_pending <= 1'b0;
            end else if (stop_cond) begin
                state <= ST_IDLE;
            end else begin
                // ACK generation (pull SDA low for one SCL low period)
                if (ack_pending && scl_fall) begin
                    sda_o       <= 1'b0;
                    ack_pending <= 1'b0;

                    // decide next state after ACK based on the byte just received
                    case (last_byte_type)
                        BT_ADDR: begin
                            if (rw == 1'b0) begin               // write transaction
                                state     <= ST_RECEIVE;
                                recv_type <= 2'd1;              // next byte is pointer
                            end else begin                      // read transaction
                                tx_shift <= read_byte(ptr);
                                ptr      <= ptr + 1;
                                state    <= ST_TRANSMIT;
                                bit_cnt  <= 3'd0;
                            end
                        end
                        BT_PTR: begin
                            state     <= ST_RECEIVE;
                            recv_type <= 2'd2;                  // subsequent bytes are data
                        end
                        BT_DATA: begin
                            // after a data‑byte write we stay in receive‑data mode
                            state     <= ST_RECEIVE;
                            recv_type <= 2'd2;
                        end
                    endcase
                end else begin
                    case (state)
                        ST_IDLE: begin
                            // nothing
                        end
                        ST_IGNORE: begin
                            // stay here until a START (handled above)
                        end
                        ST_RECEIVE: begin
                            // shift in bits on SCL rising edge
                            if (scl_rise) begin
                                rx_shift <= {rx_shift[6:0], sda_filt};
                                bit_cnt  <= bit_cnt + 1;
                                if (bit_cnt == 3'd7) begin
                                    // full byte received
                                    case (recv_type)
                                        2'd0: begin           // address byte
                                            if (rx_shift[7:1] == DEV_ADDR) begin
                                                rw          <= rx_shift[0];
                                                last_byte_type <= BT_ADDR;
                                                ack_pending <= 1'b1;
                                            end else begin
                                                state <= ST_IGNORE;
                                            end
                                        end
                                        2'd1: begin           // pointer byte
                                            ptr <= rx_shift;
                                            last_byte_type <= BT_PTR;
                                            ack_pending <= 1'b1;
                                        end
                                        2'd2: begin           // data byte (write)
                                            if (ptr <= 8'd3) begin
                                                case (ptr[1:0])
                                                    2'd0: reg_mem[0] <= rx_shift;
                                                    2'd1: reg_mem[1] <= rx_shift;
                                                    2'd2: reg_mem[2] <= rx_shift;
                                                    2'd3: reg_mem[3] <= rx_shift;
                                                endcase
                                            end
                                            ptr <= ptr + 1;
                                            last_byte_type <= BT_DATA;
                                            ack_pending <= 1'b1;
                                        end
                                    endcase
                                    bit_cnt <= 3'd0;
                                end
                            end
                        end
                        ST_TRANSMIT: begin
                            // drive data bits on SCL falling edge
                            if (scl_fall) begin
                                sda_o <= tx_shift[7 - bit_cnt];
                                if (bit_cnt == 3'd7) begin
                                    state   <= ST_WAIT_ACK;
                                    bit_cnt <= 3'd0;
                                end else begin
                                    bit_cnt <= bit_cnt + 1;
                                end
                            end
                        end
                        ST_WAIT_ACK: begin
                            // sample master's ACK on SCL rising edge
                            if (scl_rise) begin
                                if (sda_filt == 1'b0) begin
                                    // master ACKs – send next byte
                                    tx_shift <= read_byte(ptr);
                                    ptr      <= ptr + 1;
                                    state    <= ST_TRANSMIT;
                                    bit_cnt  <= 3'd0;
                                end else begin
                                    // master NACK – stop transmitting
                                    state <= ST_IDLE;
                                end
                            end
                        end
                        default: begin
                            // should not occur
                        end
                    endcase
                end
            end

            // Drive output registers
            reg0_o <= reg_mem[0];
            reg1_o <= reg_mem[1];
            reg2_o <= reg_mem[2];
            reg3_o <= reg_mem[3];
        end
    end
endmodule
