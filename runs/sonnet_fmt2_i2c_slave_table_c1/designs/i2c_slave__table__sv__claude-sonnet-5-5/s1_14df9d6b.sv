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

    // ------------------------------------------------------------
    // Input synchronisation + glitch filter (6 consecutive differing
    // samples needed to accept a change)
    // ------------------------------------------------------------
    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & ~sda_f & sda_p;
    assign stop_c   = scl_f & scl_p & sda_f & ~sda_p;

    // ------------------------------------------------------------
    // Protocol state
    // ------------------------------------------------------------
    typedef enum logic [2:0] {S_IGN, S_ADDR, S_WPTR, S_WDATA, S_RD} state_t;
    state_t state;

    logic [3:0] bitcnt;
    logic       ackph;
    logic       is_read;
    logic       m_nack;
    logic [7:0] shreg;
    logic [7:0] rd_byte;
    logic [7:0] ptr;
    logic [7:0] regs [0:3];

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = regs[0];
            8'd1:    rdval = regs[1];
            8'd2:    rdval = regs[2];
            8'd3:    rdval = regs[3];
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] newbyte;
    assign newbyte = {shreg[6:0], sda_f};

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IGN;
            bitcnt  <= 4'd0;
            ackph   <= 1'b0;
            is_read <= 1'b0;
            m_nack  <= 1'b0;
            shreg   <= 8'h00;
            rd_byte <= 8'h00;
            sda_o   <= 1'b1;
            ptr     <= 8'h00;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
        end else begin
            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                ackph  <= 1'b0;
            end else if (stop_c) begin
                state  <= S_IGN;
                bitcnt <= 4'd0;
                ackph  <= 1'b0;
            end else if (scl_rise) begin
                if (ackph) begin
                    m_nack <= sda_f;
                end else if (state == S_RD) begin
                    if (bitcnt < 4'd8) bitcnt <= bitcnt + 4'd1;
                end else if (state != S_IGN) begin
                    shreg <= newbyte;
                    if (bitcnt == 4'd7) begin
                        bitcnt <= 4'd8;
                        case (state)
                            S_ADDR: begin
                                if (newbyte[7:1] == 7'h3C) begin
                                    is_read <= newbyte[0];
                                end else begin
                                    state  <= S_IGN;
                                    bitcnt <= 4'd0;
                                end
                            end
                            S_WPTR: ptr <= newbyte;
                            S_WDATA: begin
                                if (ptr[7:2] == 6'd0) regs[ptr[1:0]] <= newbyte;
                                ptr <= ptr + 8'd1;
                            end
                            default: ;
                        endcase
                    end else begin
                        bitcnt <= bitcnt + 4'd1;
                    end
                end
            end else if (scl_fall) begin
                if (ackph) begin
                    ackph  <= 1'b0;
                    bitcnt <= 4'd0;
                    sda_o  <= 1'b1;
                    case (state)
                        S_ADDR: begin
                            if (is_read) begin
                                rd_byte <= rdval;
                                sda_o   <= rdval[7];
                                ptr     <= ptr + 8'd1;
                                state   <= S_RD;
                            end else begin
                                state <= S_WPTR;
                            end
                        end
                        S_WPTR: state <= S_WDATA;
                        S_RD: begin
                            if (m_nack) begin
                                state <= S_IGN;
                            end else begin
                                rd_byte <= rdval;
                                sda_o   <= rdval[7];
                                ptr     <= ptr + 8'd1;
                            end
                        end
                        default: ;
                    endcase
                end else if (bitcnt == 4'd8) begin
                    ackph <= 1'b1;
                    if (state == S_ADDR || state == S_WPTR || state == S_WDATA)
                        sda_o <= 1'b0;
                    else
                        sda_o <= 1'b1;
                end else begin
                    if (state == S_RD)
                        sda_o <= rd_byte[~bitcnt[2:0]];
                    else
                        sda_o <= 1'b1;
                end
            end
        end
    end

endmodule

module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            cnt  <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd5) begin
                dout <= s2;
                cnt  <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule
