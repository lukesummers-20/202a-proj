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

    // ------------------------------------------------------------------
    // Input synchronizers and glitch filters
    // A level change is accepted only after 5 consecutive clk samples
    // show the new level, so pulses of 4 clk cycles or fewer are ignored.
    // ------------------------------------------------------------------
    logic scl_s1, scl_s2, scl_f, scl_d;
    logic sda_s1, sda_s2, sda_f, sda_d;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_d   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_d   <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            scl_d  <= scl_f;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            sda_d  <= sda_f;

            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // Edge detection on filtered signals
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    always_comb begin
        scl_rise = ~scl_d & scl_f;
        scl_fall =  scl_d & ~scl_f;
        sda_rise = ~sda_d & sda_f;
        sda_fall =  sda_d & ~sda_f;
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WRITE, S_READ} state_t;
    state_t state;

    logic [3:0] cnt;       // 0..7 data bits, 8 = ack slot start, 9 = ack slot end pending
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic       first;     // first byte of a write transfer (pointer byte)
    logic       rw_q;      // direction of current transfer (1 = read)
    logic       sda_r;

    logic [7:0] rx_byte;
    logic [7:0] rd_val;

    always_comb begin
        rx_byte = {shreg[6:0], sda_f};
    end

    // Read mux for the register pointer
    always_comb begin
        if (ptr == 8'd0)      rd_val = reg0_o;
        else if (ptr == 8'd1) rd_val = reg1_o;
        else if (ptr == 8'd2) rd_val = reg2_o;
        else if (ptr == 8'd3) rd_val = reg3_o;
        else if (ptr == 8'd4) rd_val = reg4_i;
        else if (ptr == 8'd5) rd_val = reg5_i;
        else if (ptr == 8'd6) rd_val = reg6_i;
        else if (ptr == 8'd7) rd_val = reg7_i;
        else                  rd_val = 8'h00;
    end

    assign sda_o = sda_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            cnt   <= 4'd0;
            shreg <= 8'h00;
            ptr   <= 8'h00;
            first <= 1'b0;
            rw_q  <= 1'b0;
            sda_r <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (sda_fall && scl_f) begin
            // START condition: begin new transfer with address byte
            state <= S_ADDR;
            cnt   <= 4'd0;
            first <= 1'b0;
            sda_r <= 1'b1;
        end else if (sda_rise && scl_f) begin
            // STOP condition: wait for next START
            state <= S_IDLE;
            sda_r <= 1'b1;
        end else if (scl_rise) begin
            if (state != S_IDLE) begin
                if (cnt < 4'd8) begin
                    // Sample data bit
                    if (state == S_READ)
                        shreg <= {shreg[6:0], 1'b0};
                    else
                        shreg <= rx_byte;
                    cnt <= cnt + 4'd1;

                    if (state == S_ADDR && cnt == 4'd7) begin
                        if (rx_byte[7:1] == 7'h3C) begin
                            rw_q <= rx_byte[0];
                        end else begin
                            state <= S_IDLE;
                        end
                    end

                    if (state == S_WRITE && cnt == 4'd7) begin
                        if (first) begin
                            ptr   <= rx_byte;
                            first <= 1'b0;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= rx_byte;
                                8'd1: reg1_o <= rx_byte;
                                8'd2: reg2_o <= rx_byte;
                                8'd3: reg3_o <= rx_byte;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end
                end else if (cnt == 4'd8) begin
                    // Master's acknowledge sampled (read transfers)
                    cnt <= 4'd9;
                    if (state == S_READ && sda_f)
                        state <= S_IDLE;   // master NACK: send nothing more
                end
            end
        end else if (scl_fall) begin
            if (state != S_IDLE) begin
                if (cnt < 4'd8) begin
                    if (state == S_READ)
                        sda_r <= shreg[7];
                    else
                        sda_r <= 1'b1;
                end else if (cnt == 4'd8) begin
                    // Start of acknowledge slot
                    if (state == S_READ)
                        sda_r <= 1'b1;   // master drives ack
                    else
                        sda_r <= 1'b0;   // device acknowledges
                end else begin
                    // End of acknowledge slot: move to next byte
                    cnt <= 4'd0;
                    case (state)
                        S_ADDR: begin
                            if (rw_q) begin
                                state <= S_READ;
                                shreg <= rd_val;
                                ptr   <= ptr + 8'd1;
                                sda_r <= rd_val[7];
                            end else begin
                                state <= S_WRITE;
                                first <= 1'b1;
                                sda_r <= 1'b1;
                            end
                        end
                        S_WRITE: begin
                            sda_r <= 1'b1;
                        end
                        S_READ: begin
                            shreg <= rd_val;
                            ptr   <= ptr + 8'd1;
                            sda_r <= rd_val[7];
                        end
                        default: sda_r <= 1'b1;
                    endcase
                end
            end
        end
    end

endmodule
