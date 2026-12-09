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

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_RX    = 3'd1,
        S_ACKW  = 3'd2,
        S_ACKH  = 3'd3,
        S_ACKE  = 3'd4,
        S_TX    = 3'd5,
        S_TXACK = 3'd6
    } state_t;

    state_t      state;
    logic [1:0]  scl_s, sda_s;          // synchronizers
    logic        scl_f, sda_f;          // glitch-filtered lines
    logic        scl_prev, sda_prev;    // previous filtered values
    logic [2:0]  scl_cnt, sda_cnt;      // filter counters
    logic [7:0]  shift;                 // receive shift register
    logic [7:0]  txsh;                  // transmit shift register
    logic [2:0]  cnt;                   // bit counter
    logic        in_addr;               // next byte is an address byte
    logic        first;                 // next data byte is the pointer byte
    logic        is_read;               // direction of the addressed transfer
    logic [7:0]  ptr;                   // register pointer
    logic [7:0]  d_c;                   // complete received byte (combinational)
    logic [7:0]  rd_cur, rd_next;       // register value at ptr and ptr+1
    logic        scl_rise, scl_fall, start_c, stop_c;

    function automatic logic [7:0] rd(input logic [7:0] a);
        case (a)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    endfunction

    // Input filtering: a level must persist for 5 clk cycles to be accepted,
    // so pulses of 4 clk cycles or fewer are ignored.
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s    <= 2'b11;
            sda_s    <= 2'b11;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_cnt  <= 3'd0;
        end else begin
            scl_s    <= {scl_s[0], scl};
            sda_s    <= {sda_s[0], sda_i};
            scl_prev <= scl_f;
            sda_prev <= sda_f;

            if (scl_s[1] == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s[1];
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s[1] == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s[1];
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = ~sda_f & sda_prev & scl_f;
        stop_c   = sda_f & ~sda_prev & scl_f;
        d_c      = {shift[6:0], sda_f};
        rd_cur   = rd(ptr);
        rd_next  = rd(ptr + 8'd1);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            ptr     <= 8'h00;
            shift   <= 8'h00;
            txsh    <= 8'h00;
            cnt     <= 3'd0;
            in_addr <= 1'b0;
            first   <= 1'b0;
            is_read <= 1'b0;
        end else if (start_c) begin
            state   <= S_RX;
            sda_o   <= 1'b1;
            cnt     <= 3'd0;
            in_addr <= 1'b1;
            first   <= 1'b1;
        end else if (stop_c) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until a START
                end

                S_RX: begin
                    if (scl_rise) begin
                        shift <= {shift[6:0], sda_f};
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if (in_addr) begin
                                in_addr <= 1'b0;
                                if (d_c[7:1] == 7'h3C) begin
                                    is_read <= d_c[0];
                                    state   <= S_ACKW;
                                end else begin
                                    state   <= S_IDLE;
                                end
                            end else begin
                                state <= S_ACKW;
                                if (first) begin
                                    ptr   <= d_c;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= d_c;
                                        8'd1: reg1_o <= d_c;
                                        8'd2: reg2_o <= d_c;
                                        8'd3: reg3_o <= d_c;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_ACKW: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_ACKH;
                    end
                end

                S_ACKH: begin
                    if (scl_rise) state <= S_ACKE;
                end

                S_ACKE: begin
                    if (scl_fall) begin
                        if (is_read) begin
                            sda_o <= rd_cur[7];
                            txsh  <= {rd_cur[6:0], 1'b0};
                            cnt   <= 3'd1;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (cnt == 3'd0 && first == 1'b0 && 1'b0) begin
                            // unused branch (kept simple)
                        end
                        if (cnt == 3'd0) begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end else if (cnt == 3'd1 || cnt == 3'd2 || cnt == 3'd3 ||
                                     cnt == 3'd4 || cnt == 3'd5 || cnt == 3'd6 ||
                                     cnt == 3'd7) begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end else begin
                            // 8 bits already presented: release for master ACK
                            sda_o <= 1'b1;
                            state <= S_TXACK;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_rise) begin
                        ptr <= ptr + 8'd1;
                        if (sda_f == 1'b0) begin
                            txsh  <= rd_next;
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
